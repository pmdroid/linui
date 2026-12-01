import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// The review pane: a Guide tab that tells the change as ordered,
/// collapsible groups with their hunks inline, and a Diff tab with the
/// changed files on the left (grouped by the Guide's sections, or by file)
/// and their diffs on the right. Both show existing GitHub review threads
/// under the lines they are on, and the pending review (inline drafts,
/// replies, and the submit bar).
///
/// In a pull request window (`isEmbedded == false`) its controls go in the
/// window toolbar; on macOS the files are a split view column and on iOS a
/// Files button. Embedded in an issue's Review tab or the Reviews pane, the
/// controls sit in a bar above the diff, the files are a fixed column, and
/// a column too narrow for both shows the file list from a Files button.
struct PullRequestDiffPane: View {
    /// Below this width the embedded pane drops the file column.
    static let fileColumnBreakpoint: CGFloat = 760

    var model: PullRequestReviewModel
    var composer: PullRequestReviewComposer
    var guide: ReviewGuideModel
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
    @AppStorage("review.tab") var tab: ReviewPaneTab = .guide
    @AppStorage("review.diffGrouping") var grouping: DiffGrouping = .grouped
    @State var selectedFileID: PullRequestFileDiff.ID?
    @State private var showsFiles = false
    @Environment(\.openURL) private var openURL
    @Environment(AppInbox.self) private var inbox: AppInbox?

    /// The account's agent settings, which decide whether the Guide may use
    /// the agent. Nil in a window without an account.
    var agentPreferences: AgentPreferences? {
        inbox?.agent
    }

    var body: some View {
        if isEmbedded {
            GeometryReader { proxy in
                let isNarrow = proxy.size.width < Self.fileColumnBreakpoint
                VStack(spacing: 0) {
                    inlineBar(isNarrow: isNarrow)
                    Divider()
                    phaseContent(isNarrow: isNarrow)
                }
            }
            .background(LinUITheme.detail)
            .onChange(of: selectedFileID) {
                showsFiles = false
            }
            .task(id: guideTrigger) {
                updateGuide()
            }
        } else {
            phaseContent(isNarrow: false)
                .background(LinUITheme.detail)
                .toolbar {
                    toolbarContent
                }
                .task(id: guideTrigger) {
                    updateGuide()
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
            if tab == .guide {
                reviewColumn(diff) {
                    guideTab(diff)
                }
            } else if isEmbedded {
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
    private var guidedReviewURL: URL? {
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
        ToolbarItem(placement: .navigation) {
            tabPicker
        }
        ToolbarItem(placement: .navigation) {
            groupingPicker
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

    /// The embedded pane's toolbar: Guide | Diff, Grouped | By file, Files
    /// when the Diff tab's column is narrow, the diff layout, Reload, Open on
    /// GitHub, Open guided review in Linear, and Open in Window on macOS.
    private func inlineBar(isNarrow: Bool) -> some View {
        HStack(spacing: 10) {
            tabPicker
            groupingPicker
            if isNarrow, tab == .diff, let diff = model.diff {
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
                        groups: diffGroups
                    )
                    .frame(minWidth: 300, idealWidth: 360, minHeight: 320, idealHeight: 480)
                }
            }
            Spacer(minLength: 8)
            layoutPicker
                .labelsHidden()
                .fixedSize()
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
                PullRequestFileList(diff: diff, model: model, selection: $selectedFileID, groups: diffGroups)
                    .frame(width: 280)
                Divider()
                diffColumn(diff)
            }
        }
    }

    private func windowLayout(_ diff: PullRequestDiff) -> some View {
        #if os(macOS)
            NavigationSplitView {
                PullRequestFileList(diff: diff, model: model, selection: $selectedFileID, groups: diffGroups)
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
                            groups: diffGroups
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
                    groups: diffGroups,
                    groupingUnavailable: groupingUnavailableNote
                )
            }
        }
    }

    /// The summary bar, `content` (the Guide or the diff), and the submit bar.
    private func reviewColumn(_ diff: PullRequestDiff, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            PullRequestSummaryBar(
                diff: diff,
                viewedCount: model.viewedCount,
                issueIdentifier: issueIdentifier
            )
            Divider()
            content()
            Divider()
            ReviewSubmitBar(
                diff: diff,
                composer: composer,
                viewerLogin: github?.account?.login,
                isSample: isSample,
                onSubmitted: { await model.load() }
            )
        }
        .environment(composer)
    }

    @ViewBuilder
    private func failure(_ error: PullRequestLoadError) -> some View {
        if error.needsGitHubConnection, let github, github.account == nil {
            // The prompt explains why GitHub is needed and runs the device flow.
            ScrollView {
                GitHubConnectView(connection: github)
                    .frame(maxWidth: 520)
                    .padding(20)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
                    .padding(32)
                    .frame(maxWidth: .infinity)
            }
        } else {
            failureMessage(error)
        }
    }

    private func failureMessage(_ error: PullRequestLoadError) -> some View {
        ContentUnavailableView {
            Label(error.title, systemImage: error.isAccessProblem ? "lock" : "exclamationmark.triangle")
        } description: {
            Text(error.message)
        } actions: {
            Button("Try Again") {
                Task { await model.load() }
            }
            if case let .ssoRequired(url) = error, let url {
                Button("Authorize on GitHub") {
                    openURL(url)
                }
            }
            Button("Open on GitHub") {
                openURL(model.ref.url)
            }
            if let guidedReviewURL {
                Button("Open guided review in Linear") {
                    openURL(guidedReviewURL)
                }
            }
            if let issueURL {
                Button("Open in Linear") {
                    openURL(issueURL)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
