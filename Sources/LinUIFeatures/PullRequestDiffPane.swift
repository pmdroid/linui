import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// The changed files, their diff, and the sticky review footer.
struct PullRequestDiffPane: View {
    /// Below this width the embedded pane drops the file column.
    static let fileColumnBreakpoint: CGFloat = 760

    var model: PullRequestReviewModel
    var composer: PullRequestReviewComposer
    var suggestion: ReviewSuggestionModel
    var isSample: Bool
    /// Shows the connect prompt when loading needs a GitHub account. Nil in
    /// the sample workspace.
    var github: GitHubConnection?
    var issueURL: URL?
    var issueIdentifier: String?
    /// True inside another window's detail column.
    var isEmbedded = false
    /// What Open in Window opens. Set only when embedded on macOS.
    var windowRequest: PullRequestWindowRequest?

    @AppStorage("review.diffLayout") var layout: DiffLayout = .unified
    @State var selectedFileID: PullRequestFileDiff.ID?
    @State private var lineJump: DiffLineJump?
    @State private var showsFiles = false
    @Environment(\.openURL) var openURL
    @Environment(AppInbox.self) private var inbox: AppInbox?

    private struct SuggestionTrigger: Equatable {
        var diff: PullRequestDiff?
        var settings: AgentSettings
    }

    private var suggestionTrigger: SuggestionTrigger {
        SuggestionTrigger(diff: model.diff, settings: inbox?.agent.settings ?? AgentSettings())
    }

    private func updateSuggestion() {
        let trigger = suggestionTrigger
        suggestion.update(diff: trigger.diff, settings: trigger.settings)
    }

    private var askCodexButton: some View {
        Button {
            suggestion.regenerate()
        } label: {
            if suggestion.isGenerating {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Codex is drafting a suggestion")
            } else {
                Label("Ask Codex", systemImage: "sparkles")
            }
        }
        .disabled(!suggestion.canRegenerate)
        .help("Ask Codex to draft a review suggestion")
    }

    var body: some View {
        if isEmbedded {
            GeometryReader { proxy in
                let isNarrow = proxy.size.width < Self.fileColumnBreakpoint
                VStack(spacing: 0) {
                    // The header stays put while the diff scrolls.
                    if let diff = model.diff {
                        summaryBar(diff)
                        Divider()
                    }
                    inlineBar(isNarrow: isNarrow)
                    Divider()
                    phaseContent(isNarrow: isNarrow)
                }
            }
            .background(LinUITheme.detail)
            .onChange(of: selectedFileID) {
                showsFiles = false
            }
            .task(id: suggestionTrigger) {
                updateSuggestion()
            }
        } else {
            phaseContent(isNarrow: false)
                .background(LinUITheme.detail)
                .toolbar {
                    toolbarContent
                }
                .task(id: suggestionTrigger) {
                    updateSuggestion()
                }
        }
    }

    @ViewBuilder
    private func phaseContent(isNarrow: Bool) -> some View {
        switch model.phase {
        case .loading:
            ProgressView("Loading pull request…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(error):
            failure(error)
        case let .loaded(diff):
            if isEmbedded {
                embeddedLayout(diff, isNarrow: isNarrow)
            } else {
                windowLayout(diff)
            }
        }
    }

    // MARK: Controls

    private var layoutPicker: some View {
        Picker("Layout", selection: $layout) {
            ForEach(DiffLayout.allCases) { layout in
                Text(layout.label).tag(layout)
            }
        }
        .pickerStyle(.segmented)
        .help("Show the diff in one column or side by side")
    }

    private var reloadButton: some View {
        Button {
            Task { await model.load() }
        } label: {
            Label("Reload", systemImage: "arrow.clockwise")
        }
        .help("Load the pull request again")
    }

    private var gitHubButton: some View {
        Button {
            openURL(model.diff?.metadata.url ?? model.ref.url)
        } label: {
            Label("Open on GitHub", systemImage: "arrow.up.forward.square")
        }
        .help("Open the pull request on GitHub")
    }

    /// Linear's Guide has no public API, so LinUI links to it
    /// (docs/guided-review-spike.md).
    var guidedReviewURL: URL? {
        model.ref.key.linearReviewURL
    }

    private func guidedReviewButton(_ url: URL) -> some View {
        Button {
            openURL(url)
        } label: {
            Label("Open guided review in Linear", systemImage: "signpost.right")
        }
        .help("Open this pull request in Linear Diffs, where its guided review lives")
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem {
            askCodexButton
        }
        ToolbarItem {
            layoutPicker
        }
        ToolbarItem {
            reloadButton
        }
        ToolbarItem {
            gitHubButton
        }
        if let guidedReviewURL {
            ToolbarItem {
                guidedReviewButton(guidedReviewURL)
            }
        }
        if let issueURL {
            ToolbarItem {
                Button("Open in Linear") {
                    openURL(issueURL)
                }
                .help("Open the linked issue in Linear")
            }
        }
    }

    private func inlineBar(isNarrow: Bool) -> some View {
        HStack(spacing: 10) {
            if isNarrow, let diff = model.diff {
                Button {
                    showsFiles = true
                } label: {
                    Label("Files", systemImage: "list.bullet")
                }
                .help("Show the changed files")
                .popover(isPresented: $showsFiles) {
                    PullRequestFileList(
                        diff: diff,
                        model: model,
                        selection: $selectedFileID,
                        groups: nil
                    )
                    .frame(minWidth: 300, idealWidth: 360, minHeight: 320, idealHeight: 480)
                }
            }
            Spacer(minLength: 8)
            layoutPicker
                .labelsHidden()
                .fixedSize()
            askCodexButton
            reloadButton
                .labelStyle(.iconOnly)
            gitHubButton
                .labelStyle(.iconOnly)
            if let guidedReviewURL {
                guidedReviewButton(guidedReviewURL)
                    .labelStyle(.iconOnly)
            }
            if let windowRequest {
                OpenPullRequestWindowButton(request: windowRequest)
                    .labelStyle(.iconOnly)
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: Layout

    @ViewBuilder
    private func embeddedLayout(_ diff: PullRequestDiff, isNarrow: Bool) -> some View {
        if isNarrow {
            diffColumn(diff)
        } else {
            HStack(spacing: 0) {
                PullRequestFileList(diff: diff, model: model, selection: $selectedFileID, groups: nil)
                    .frame(width: 280)
                Divider()
                diffColumn(diff)
            }
        }
    }

    private func windowLayout(_ diff: PullRequestDiff) -> some View {
        #if os(macOS)
            NavigationSplitView {
                PullRequestFileList(diff: diff, model: model, selection: $selectedFileID, groups: nil)
                    .navigationSplitViewColumnWidth(min: 220, ideal: 300, max: 480)
            } detail: {
                diffColumn(diff)
            }
        #else
            diffColumn(diff)
                .toolbar {
                    ToolbarItem {
                        Button {
                            showsFiles = true
                        } label: {
                            Label("Files", systemImage: "list.bullet")
                        }
                    }
                }
                .sheet(isPresented: $showsFiles) {
                    NavigationStack {
                        PullRequestFileList(
                            diff: diff,
                            model: model,
                            selection: $selectedFileID,
                            groups: nil
                        )
                        .navigationTitle("Files")
                    }
                    .presentationDetents([.medium, .large])
                }
                .onChange(of: selectedFileID) {
                    showsFiles = false
                }
        #endif
    }

    private func diffColumn(_ diff: PullRequestDiff) -> some View {
        reviewColumn(diff) {
            if diff.files.isEmpty {
                ContentUnavailableView(
                    "No changed files",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("This pull request doesn't change any files.")
                )
            } else {
                PullRequestDiffList(
                    diff: diff,
                    model: model,
                    layout: layout,
                    selection: $selectedFileID,
                    lineJump: $lineJump
                )
            }
        }
    }

    private func summaryBar(_ diff: PullRequestDiff) -> some View {
        PullRequestSummaryBar(
            diff: diff,
            viewedCount: model.viewedCount,
            issueIdentifier: issueIdentifier,
            issueURL: issueURL
        )
    }

    /// The summary bar (embedded, it is above the controls instead), the
    /// review suggestion, `content` (the diff), and the submit
    /// bar.
    private func reviewColumn(_ diff: PullRequestDiff, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            if !isEmbedded {
                summaryBar(diff)
                Divider()
            }
            ReviewSuggestionCard(model: suggestion, composer: composer) { comment in
                lineJump = DiffLineJump(path: comment.path, anchor: comment.anchor)
                selectedFileID = comment.path
            }
            content()
            Divider()
            ReviewSubmitBar(
                diff: diff,
                composer: composer,
                viewerLogin: github?.account?.login,
                isSample: isSample,
                suggestedEvent: suggestion.suggestion?.verdict.event,
                onSubmitted: { await model.load() }
            )
        }
        .environment(composer)
    }
}
