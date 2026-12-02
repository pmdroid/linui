import Foundation
import GitHubAPI
import LinUICore

/// The pull request a pull request notification opens in the detail column,
/// or why it can't open one yet.
///
/// The pull request comes from `PullRequestRef(inboxItem:issue:)`: a GitHub
/// pull request URL on the row, else the first GitHub pull request linked to
/// the row's issue. Linear's `PullRequestNotification` carries only an
/// opaque `pullRequestId` (docs/api-findings.md), so a row without either
/// is `.unresolved`; LinUI never guesses a GitHub URL.
public enum InboxPullRequestTarget: Equatable, Sendable {
    /// The row's issue is still loading, and its linked pull request with it.
    case loading
    /// The row's issue didn't load, and nothing cached names a pull request.
    case failed(message: String)
    /// Nothing names a GitHub pull request LinUI can open.
    case unresolved
    case pullRequest(PullRequestRef)

    /// - Parameters:
    ///   - issue: the row's issue when it is loaded or cached.
    ///   - issueError: why loading the row's issue failed, if it did.
    public init(item: InboxItem, issue: IssueDetail?, issueError: String? = nil) {
        if let ref = PullRequestRef(inboxItem: item, issue: issue) {
            self = .pullRequest(ref)
        } else if item.issueID == nil || issue != nil {
            self = .unresolved
        } else if let issueError {
            self = .failed(message: issueError)
        } else {
            self = .loading
        }
    }

    public var ref: PullRequestRef? {
        if case let .pullRequest(ref) = self {
            return ref
        }
        return nil
    }
}

public extension PullRequestRef {
    /// The pull request an inbox row is about: a GitHub pull request URL on
    /// the row itself, else the first GitHub pull request linked to its
    /// issue (from cached issue detail). Linear's `PullRequestNotification`
    /// carries only an opaque `pullRequestId` no public query resolves
    /// (docs/api-findings.md), so a pull request row without an issue has none.
    init?(inboxItem item: InboxItem, issue: IssueDetail?) {
        if let url = item.url, let ref = PullRequestURLParser.parse(url) {
            self = ref
            return
        }
        guard let ref = issue?.linkedPullRequests.lazy.compactMap(PullRequestRef.init(linked:)).first else {
            return nil
        }
        self = ref
    }
}
