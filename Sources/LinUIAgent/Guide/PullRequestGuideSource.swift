import Foundation
import GitHubAPI
import LinUICore

/// Where inbox Guide summaries get a pull request's current head commit and,
/// on a cache miss, what a Guide is made from.
public protocol PullRequestGuideSource: Sendable {
    /// The pull request's head commit now. One small request: it decides
    /// which stored Guide is current.
    func headSHA(of ref: PullRequestRef) async throws -> String?
    /// The diff, commits and linked issue `GuideGenerator` needs. Only
    /// loaded when no Guide is stored for the head.
    func guideInput(for ref: PullRequestRef, issue: GuideLinkedIssue?) async throws -> GuideInput
}

/// `PullRequestGuideSource` over GitHub's REST API: `GET /pulls/{n}` for the
/// head, then the same files and commits the Review tab and `GuideInput`
/// use. Both clients take the transport that adds the GitHub token; without
/// a GitHub account every call throws, and the rows stay as they are.
public struct GitHubGuideSource: PullRequestGuideSource {
    private let diffs: PullRequestDiffClient
    private let pulls: PullRequestReviewClient

    public init(diffs: PullRequestDiffClient, pulls: PullRequestReviewClient) {
        self.diffs = diffs
        self.pulls = pulls
    }

    public func headSHA(of ref: PullRequestRef) async throws -> String? {
        try await pulls.headSHA(of: ref)
    }

    /// Commits that fail to load leave the Guide without them, as in `GuideInput`.
    public func guideInput(for ref: PullRequestRef, issue: GuideLinkedIssue?) async throws -> GuideInput {
        let snapshot = try await diffs.load(ref)
        let commits = await (try? diffs.commits(ref)) ?? []
        return GuideInput(diff: PullRequestDiff(snapshot), commits: commits, issue: issue)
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
