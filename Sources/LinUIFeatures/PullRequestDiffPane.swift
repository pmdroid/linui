import GitHubAPI
import SwiftUI

/// The review pane: changed files on the left, their diffs on the right,
/// existing GitHub review threads under the lines they are on, and the
/// pending review (inline drafts, replies, and the submit bar).
/// On iOS the diffs fill the sheet and the file list is a Files button.
struct PullRequestDiffPane: View {
    var model: PullRequestReviewModel
    var composer: PullRequestReviewComposer
    var isSample: Bool
    /// Shows the connect prompt when loading needs a GitHub account. Nil in
    /// the sample workspace.
    var github: GitHubConnection?
    var issueURL: URL?
    var issueIdentifier: String?

    @AppStorage("review.diffLayout") private var layout: DiffLayout = .unified
    @State private var selectedFileID: PullRequestFileDiff.ID?
    #if os(iOS)
        @State private var showsFiles = false
    #endif
    @Environment(\.openURL) private var openURL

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
            }
        }
        .background(LinUITheme.detail)
        .toolbar {
            toolbarContent
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem {
            Picker("Layout", selection: $layout) {
                ForEach(DiffLayout.allCases) { layout in
                    Text(layout.label).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .help("Show the diff in one column or side by side")
        }
        ToolbarItem {
            Button {
                Task { await model.load() }
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .help("Load the pull request again")
        }
        ToolbarItem {
            Button {
                openURL(model.diff?.metadata.url ?? model.ref.url)
            } label: {
                Label("Open on GitHub", systemImage: "arrow.up.forward.square")
            }
            .help("Open the pull request on GitHub")
        }
        if let issueURL {
            ToolbarItem {
                Button("Open in Linear") {
                    openURL(issueURL)
                }
                .help("Guided Reviews and other Linear-only review features live in Linear")
            }
        }
    }

    private func loaded(_ diff: PullRequestDiff) -> some View {
        #if os(macOS)
            NavigationSplitView {
                PullRequestFileList(diff: diff, model: model, selection: $selectedFileID)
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
                        PullRequestFileList(diff: diff, model: model, selection: $selectedFileID)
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
        VStack(spacing: 0) {
            PullRequestSummaryBar(
                diff: diff,
                viewedCount: model.viewedCount,
                issueIdentifier: issueIdentifier
            )
            Divider()
            if diff.files.isEmpty {
                ContentUnavailableView(
                    "No changed files",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("This pull request doesn't change any files.")
                )
            } else {
                PullRequestDiffList(diff: diff, model: model, layout: layout, selection: $selectedFileID)
            }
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
            if let issueURL {
                Button("Open in Linear") {
                    openURL(issueURL)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Title, state, branches, totals and the submitted reviews.
private struct PullRequestSummaryBar: View {
    var diff: PullRequestDiff
    var viewedCount: Int
    var issueIdentifier: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(diff.metadata.state.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(stateColor.opacity(0.25)))
                    .foregroundStyle(stateColor)
                Text(diff.metadata.title)
                    .font(.headline)
                    .lineLimit(1)
                    .textSelection(.enabled)
                Text("#\(diff.metadata.number)")
                    .foregroundStyle(.secondary)
                Spacer()
                DiffStat(additions: diff.additions, deletions: diff.deletions)
            }
            HStack(spacing: 6) {
                Text("@\(diff.metadata.author.login) wants to merge")
                Text(diff.metadata.headRef).monospaced()
                Text("into")
                Text(diff.metadata.baseRef).monospaced()
                if let issueIdentifier {
                    Text("· \(issueIdentifier)")
                }
                Spacer()
                Text("\(viewedCount) of \(diff.files.count) files viewed")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if !diff.reviews.isEmpty {
                reviews
            }
            if diff.filesTruncated {
                Label(
                    "GitHub lists at most 3,000 files. Open the pull request on GitHub to see the rest.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var reviews: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(diff.reviews) { review in
                    Text("@\(review.author.login) \(review.state.label)")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(reviewColor(review.state).opacity(0.2)))
                        .foregroundStyle(reviewColor(review.state))
                        .help(review.body.isEmpty ? review.state.label : review.body)
                }
            }
        }
    }

    private var stateColor: Color {
        switch diff.metadata.state {
        case .open: .green
        case .draft: .secondary
        case .merged: .purple
        case .closed: .red
        }
    }

    private func reviewColor(_ state: PullRequestReview.State) -> Color {
        switch state {
        case .approved: .green
        case .changesRequested: .red
        case .commented, .dismissed, .pending: .secondary
        }
    }
}

struct DiffStat: View {
    var additions: Int
    var deletions: Int

    var body: some View {
        HStack(spacing: 4) {
            Text("+\(additions)").foregroundStyle(.green)
            Text("−\(deletions)").foregroundStyle(.red)
        }
        .font(.caption.monospacedDigit().weight(.medium))
    }
}

/// The changed files with their +/- counts, comment counts and local
/// "viewed" checkboxes. `List` only builds the rows on screen.
struct PullRequestFileList: View {
    var diff: PullRequestDiff
    var model: PullRequestReviewModel
    @Binding var selection: PullRequestFileDiff.ID?

    var body: some View {
        List(selection: $selection) {
            Section("\(diff.files.count) files") {
                ForEach(diff.files) { file in
                    row(file)
                        .tag(file.id)
                }
            }
        }
    }

    private func row(_ file: PullRequestFileDiff) -> some View {
        HStack(spacing: 8) {
            ViewedToggle(isOn: viewed(file))
            Image(systemName: FileStatusStyle.symbol(file.file.status))
                .foregroundStyle(FileStatusStyle.color(file.file.status))
                .help(file.file.status.capitalized)
            VStack(alignment: .leading, spacing: 1) {
                Text(fileName(file.file.filename))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .opacity(model.isViewed(file) ? 0.55 : 1)
                Text(directory(file.file.filename))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            if file.threadCount > 0 {
                Label("\(file.threadCount)", systemImage: "text.bubble")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            DiffStat(additions: file.file.additions, deletions: file.file.deletions)
        }
        .help(file.file.filename)
    }

    private func viewed(_ file: PullRequestFileDiff) -> Binding<Bool> {
        Binding(
            get: { model.isViewed(file) },
            set: { model.setViewed($0, for: file) }
        )
    }

    private func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private func directory(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : "/"
    }
}

/// A "Viewed" checkbox. On macOS it uses the native checkbox style.
struct ViewedToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle("Viewed", isOn: $isOn)
            .labelsHidden()
            .help(isOn ? "Viewed. Uncheck to mark as not viewed" : "Mark as viewed")
        #if os(macOS)
            .toggleStyle(.checkbox)
        #endif
    }
}

enum FileStatusStyle {
    static func symbol(_ status: String) -> String {
        switch status {
        case "added": "plus.square"
        case "removed": "minus.square"
        case "renamed", "copied": "arrow.right.square"
        default: "pencil.line"
        }
    }

    static func color(_ status: String) -> Color {
        switch status {
        case "added": .green
        case "removed": .red
        case "renamed", "copied": .blue
        default: .orange
        }
    }
}
