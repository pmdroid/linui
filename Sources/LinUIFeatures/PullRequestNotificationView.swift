import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// The detail column for a notification about a pull request: a review
/// request, a comment, a mention, an approval. The message shrinks to a
/// one-line banner, and the rest of the column is the pull request's
/// header, Guide | Diff and submit bar: the same `InlinePullRequestReview`
/// as an issue's Review tab and the Reviews pane.
///
/// The pull request is `InboxPullRequestTarget`: a GitHub URL on the row,
/// else the first GitHub pull request linked to the row's issue, which
/// loads first. Without either the column explains why and links to Linear.
struct PullRequestNotificationView: View {
    let item: InboxItem
    let store: IssueDetailStore
    let triage: TriageControls?

    @State private var snapshot: IssueDetailSnapshot?
    @Environment(\.reviewsUseSampleData) private var usesSampleData
    @Environment(GitHubConnection.self) private var github: GitHubConnection?
    @Environment(\.openURL) private var openURL

    init(item: InboxItem, store: IssueDetailStore, triage: TriageControls?) {
        self.item = item
        self.store = store
        self.triage = triage
    }

    var body: some View {
        VStack(spacing: 0) {
            NotificationBanner(item: item)
            if let triage, let suggestion = triage.coordinator.suggestion(for: item.id) {
                TriageSuggestionCard(suggestion: suggestion, controls: triage)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: item.issueID) {
            await load()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch target {
        case .loading:
            loading
        case let .failed(message):
            failed(message)
        case .unresolved:
            unresolved
        case let .pullRequest(ref):
            InlinePullRequestReview(
                request: PullRequestWindowRequest(
                    ref: ref,
                    issueURL: issueURL,
                    issueIdentifier: issue?.identifier ?? item.issueIdentifier,
                    usesSampleData: usesSampleData
                ),
                linkedIssue: issue.map { GuideLinkedIssue($0) }
            )
        }
    }

    // MARK: The row's issue

    var target: InboxPullRequestTarget {
        InboxPullRequestTarget(item: item, issue: issue, issueError: snapshot?.errorMessage)
    }

    private var issue: IssueDetail? {
        guard let issueID = item.issueID else {
            return nil
        }
        if let snapshot, snapshot.issueID == issueID, let detail = snapshot.detail {
            return detail
        }
        return store.cachedDetail(id: issueID)
    }

    /// The issue in Linear: from its detail, else the row's own link.
    private var issueURL: URL? {
        issue?.url ?? (item.issueID == nil ? nil : item.url)
    }

    private func load() async {
        guard let issueID = item.issueID else {
            return
        }
        for await next in store.snapshots(for: issueID) {
            snapshot = next
        }
    }

    private func retry() {
        snapshot = nil
        Task {
            await load()
        }
    }

    // MARK: States

    /// The issue that names the pull request is loading: what is known of it.
    private var loading: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let identifier = item.issueIdentifier {
                    Text(identifier)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LinUITheme.accent)
                }
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
            }
            ProgressView("Loading pull request…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
    }

    private func failed(_ message: String) -> some View {
        ContentUnavailableView {
            Label(
                "Couldn't load \(item.issueIdentifier ?? "the issue")",
                systemImage: "exclamationmark.triangle"
            )
        } description: {
            Text("LinUI finds the pull request through the issue. \(message)")
        } actions: {
            Button("Retry", action: retry)
            openInLinearButton
        }
    }

    /// Nothing names a GitHub pull request: say why, and offer Linear, and
    /// GitHub when it isn't connected.
    private var unresolved: some View {
        ScrollView {
            VStack(spacing: 16) {
                ContentUnavailableView {
                    Label("LinUI can't open this pull request", systemImage: "arrow.triangle.pull")
                } description: {
                    Text(unresolvedReason)
                } actions: {
                    openInLinearButton
                }
                if let github, github.account == nil, !usesSampleData {
                    GitHubConnectView(connection: github, showsIntro: false)
                    Text(
                        "With GitHub connected, pull requests waiting for your review are listed under Reviews."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: 520)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
    }

    private var unresolvedReason: String {
        if item.issueID != nil {
            return "\(issue?.identifier ?? item.issueIdentifier ?? "The issue") has no linked GitHub pull request."
        }
        return """
        Linear shares only an internal ID for this pull request, not its GitHub address, \
        so LinUI can't load it. Open it in Linear instead.
        """
    }

    @ViewBuilder
    private var openInLinearButton: some View {
        if let url = item.url ?? issue?.url {
            Button(NotificationBanner.openLabel(for: url)) {
                openURL(url)
            }
        }
    }
}

/// The notification above a pull request: who did what, a one-line quote of
/// the message, and when. The full message card would push the pull request
/// out of view.
struct NotificationBanner: View {
    var item: InboxItem

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 8) {
            AvatarView(person: item.actor, size: 22)
                .overlay(alignment: .bottomTrailing) {
                    NotificationKindIcon(kind: item.kind, size: 12)
                        .offset(x: 4, y: 4)
                }
            headline
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(item.snippet.isEmpty ? item.summary : item.snippet)
            Spacer(minLength: 8)
            Text(RelativeTime.string(from: item.createdAt, style: .sentence))
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(Text(item.createdAt, format: .dateTime.weekday().month().day().hour().minute()))
            if let url = item.url {
                Button {
                    openURL(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(Self.openLabel(for: url))
                .accessibilityLabel(Self.openLabel(for: url))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    /// "Maya Chen requested your review “Could you look at…”".
    private var headline: Text {
        let name = Text(item.actor.displayName).fontWeight(.semibold)
        let label = Text(item.eventLabel).foregroundStyle(.secondary)
        guard let quote = item.bannerQuote else {
            return Text("\(name) \(label)")
        }
        return Text("\(name) \(label)  \(Text("“\(quote)”"))")
    }

    static func openLabel(for url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        return host.hasSuffix("github.com") ? "Open on GitHub" : "Open in Linear"
    }
}
