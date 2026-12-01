import Foundation
import GitHubAPI
import LinearAPI
import LinUIAgent
import LinUICore

/// Guide summaries on inbox rows (PAS-3078). They read pull request heads
/// and diffs with the app's GitHub account, find a row's pull request through
/// the issue detail triage already has, and get their generator from the
/// same agent settings as triage (`applyAgentSettings`).
extension AppInbox {
    func liveGuides(for controller: InboxController, triage: TriageCoordinator) -> GuideSummaryCoordinator {
        let guides = GuideSummaryCoordinator(
            inbox: controller,
            store: guideStore,
            source: githubTokens.map(Self.guideSource)
        )
        guides.issueDetails = { [weak triage] id in
            triage?.cachedIssue(id)
        }
        return guides
    }

    /// Without a GitHub account every request throws
    /// `GitHubTokenStoreError.notConnected`, and rows keep what they show.
    private static func guideSource(_ tokens: GitHubTokenStore) -> GitHubGuideSource {
        let transport = GitHubAuthorizedTransport(tokenStore: tokens, base: URLSessionTransport())
        return GitHubGuideSource(
            diffs: PullRequestDiffClient(transport: transport),
            pulls: PullRequestReviewClient(transport: transport)
        )
    }
}
