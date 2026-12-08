import GitHubAPI
import LinUIAgent
import SwiftUI

struct PullRequestReviewView: View {
    var model: PullRequestReviewModel
    var composer: PullRequestReviewComposer
    var suggestion: ReviewSuggestionModel
    var isSample: Bool
    var github: GitHubConnection?
    var diffClient: PullRequestDiffClient?
    var headClient: (any PullRequestReviewSubmitting)?
    var issueURL: URL?
    var issueIdentifier: String?
    var allowsAutomaticAsk = false
    var windowRequest: PullRequestWindowRequest?

    @AppStorage("review.diffLayout") private var layout: DiffLayout = .unified
    @AppStorage("review.treeWidth") private var treeWidth = 262.0
    @AppStorage("review.hideViewed") private var hideViewed = false
    @AppStorage("agent.autoAskCodex") private var autoAsk = false
    @State private var jump: SuggestedReviewComment?
    @State private var filter = ""
    @FocusState private var filterFocused: Bool
    @State private var selection: PullRequestFileDiff.ID?
    @State private var showsTree = true
    @State private var resizeStart: Double?
    @State private var showsFiles = false
    @State private var showsSuggestion = true
    @State private var showsLocalAgent = false
    @State private var collapseAll = 0
    @Environment(\.openURL) var openURL
    @Environment(AppInbox.self) private var inbox: AppInbox?

    private var settings: AgentSettings {
        inbox?.agent.settings ?? AgentSettings()
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView("Loading pull request…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(error):
                failure(error)
            case let .loaded(diff):
                loaded(diff)
                    .onAppear { DebugLog.diffVisible(model.loadStarted.duration(to: .now)) }
                    .onChange(of: diff.metadata.headSHA) {
                        DebugLog.diffVisible(model.loadStarted.duration(to: .now))
                    }
                    .onChange(of: suggestion.phase) { old, new in
                        if old == .generating, new != .generating, let start = suggestion.startedAt {
                            DebugLog.askCodexFinished(seconds: Date().timeIntervalSince(start))
                        }
                    }
                    .task(id: diff.metadata.headSHA) { await monitorHead() }
                    .task(id: SuggestionInput(diff: diff, settings: settings)) {
                        suggestion.update(diff: diff, settings: settings)
                        if allowsAutomaticAsk, autoAsk, !isSample {
                            await suggestion.askAutomatically()
                        }
                    }
            }
        }
        .background(LinUITheme.detail)
    }

    private func loaded(_ diff: PullRequestDiff) -> some View {
        let files = diff.files.filter { !hideViewed || !model.isViewed($0) }.sorted {
            let left = rank($0.id)
            let right = rank($1.id)
            return left == right ? $0.id.localizedStandardCompare($1.id) == .orderedAscending : left < right
        }
        return GeometryReader { proxy in
            let narrow = proxy.size.width < 700
            VStack(spacing: 0) {
                PullRequestSummaryBar(
                    diff: diff,
                    issueIdentifier: issueIdentifier, issueURL: issueURL
                )
                Divider()
                #if os(macOS)
                    if let inbox {
                        Picker("Review content", selection: $showsLocalAgent) {
                            Text("Diff").tag(false)
                            Text("Local agent").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        Divider()
                        if showsLocalAgent {
                            LocalAgentSessionsView(
                                runs: inbox.agentRuns,
                                offReason: AgentOffReason.resolve(for: settings)
                            )
                        } else {
                            diffContent(diff, files: files, narrow: narrow)
                        }
                    } else {
                        diffContent(diff, files: files, narrow: narrow)
                    }
                #else
                    diffContent(diff, files: files, narrow: narrow)
                #endif
            }
        }
        .environment(composer)
        .onKeyPress("/") {
            guard !showsLocalAgent else { return .ignored }
            showsTree = true
            filterFocused = true
            return .handled
        }
    }

    @ViewBuilder
    private func diffContent(
        _ diff: PullRequestDiff,
        files: [PullRequestFileDiff],
        narrow: Bool
    ) -> some View {
        if model.hasNewCommits {
            HStack {
                Text(suggestion
                    .suggestion == nil ? "New commits" : "New commits · Codex review is outdated")
                Spacer()
                Button("Reload") { Task { await model.load() } }
            }
            .font(.callout)
            .padding(8)
        }
        toolbar(narrow: narrow, diff: diff, files: files)
        Divider()
        columns(diff, files: files, narrow: narrow)
        Divider()
        Text(
            "j/k File  ·  n/p Hunk  ·  v Viewed  ·  c Comment  ·  u Layout  ·  / Filter  ·  ⌘↩ Submit comment"
        )
        .font(.caption2.monospaced())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(5)
        Divider()
        ReviewSubmitBar(
            diff: diff, composer: composer, viewerLogin: github?.account?.login,
            isSample: isSample,
            suggestedEvent: model.hasNewCommits ? nil : suggestion.suggestion?.verdict.event,
            onSubmitted: { await model.load() }
        )
    }

    private func columns(_ diff: PullRequestDiff, files: [PullRequestFileDiff], narrow: Bool) -> some View {
        HStack(spacing: 0) {
            if showsTree, !narrow {
                fileTree(diff, files: files)
                    .frame(width: treeWidth)
                treeDivider
            }
            VStack(spacing: 0) {
                ReviewSuggestionCard(
                    model: suggestion, composer: composer, showInDiff: { comment in
                        hideViewed = false
                        jump = comment
                    }, isExpanded: $showsSuggestion
                )
                PullRequestDiffList(
                    diff: diff, model: model, layout: $layout, suggestion: suggestion, jump: jump,
                    filterFocused: $filterFocused, diffClient: diffClient, files: files,
                    collapseAll: collapseAll,
                    selection: $selection
                )
            }
        }
    }

    private func monitorHead() async {
        guard let headClient else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await model.checkHead(using: headClient)
        }
    }

    private func rank(_ path: String) -> Int {
        switch DiffFileClassifier.classify(path) {
        case .unclassified, .config: 0
        case .test: 1
        case .lowSignal: 2
        }
    }

    private var treeDivider: some View {
        Rectangle()
            .fill(LinUITheme.hairline)
            .frame(width: 1)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                let start = resizeStart ?? treeWidth
                resizeStart = start
                treeWidth = min(420, max(180, start + Double(value.translation.width)))
            }.onEnded { _ in resizeStart = nil })
    }

    private func fileTree(_ diff: PullRequestDiff, files: [PullRequestFileDiff]) -> some View {
        PullRequestFileList(
            diff: diff, files: files, model: model, suggestion: suggestion,
            selection: $selection, filter: $filter, filterFocus: $filterFocused
        )
    }

    private func toolbar(narrow: Bool, diff: PullRequestDiff, files: [PullRequestFileDiff]) -> some View {
        HStack(spacing: 8) {
            Button {
                if narrow {
                    showsFiles.toggle()
                } else {
                    showsTree.toggle()
                }
            } label: {
                Label("Files", systemImage: "sidebar.left")
            }
            .popover(isPresented: $showsFiles) {
                fileTree(diff, files: files)
                    .frame(width: 300, height: 360)
            }
            Picker("Layout", selection: $layout) {
                ForEach(DiffLayout.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button("Collapse all") { collapseAll += 1 }
            Toggle("Hide viewed", isOn: $hideViewed)
                .toggleStyle(.button)
            Button {
                Task { await model.load() }
            } label: {
                Label("Reload", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }
            if let windowRequest {
                OpenPullRequestWindowButton(request: windowRequest)
                    .labelStyle(.iconOnly)
            }
            Spacer(minLength: 4)
            askCodex
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .onChange(of: selection) { showsFiles = false }
    }

    @ViewBuilder
    private var askCodex: some View {
        if suggestion.isGenerating {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = Int(context.date.timeIntervalSince(suggestion.startedAt ?? context.date))
                Text("Codex reviewing… (\(max(0, seconds)) s)")
                    .foregroundStyle(.secondary)
            }
            Button("Stop") { suggestion.cancel() }
        } else if suggestion.suggestion != nil {
            Button {
                showsSuggestion.toggle()
            } label: {
                HStack(spacing: 5) {
                    Label("Codex review", systemImage: "sparkle")
                    ForEach(suggestion.visibleSections) { section in
                        Text(section.comments.count, format: .number)
                            .foregroundStyle(section.severity.tint)
                            .accessibilityLabel("\(section.comments.count) \(section.severity.title)")
                    }
                }
            }
        } else if let reason = suggestion.engine.offReason(settings) {
            Menu("Ask Codex") {
                Text(reason.message)
                AgentSettingsButton()
            }
        } else {
            Button("Ask Codex") {
                showsSuggestion = true
                suggestion.regenerate()
            }
            .disabled(!suggestion.canRegenerate)
        }
    }

    private struct SuggestionInput: Equatable {
        var diff: PullRequestDiff
        var settings: AgentSettings
    }
}
