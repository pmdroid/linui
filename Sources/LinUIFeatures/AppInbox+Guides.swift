import Foundation
import GitHubAPI
import LinearAPI
import LinUIAgent
import LinUICore

/// Guide summaries on inbox rows (PAS-3078). They read pull request heads
/// and diffs with the app's GitHub account, find a row's pull request through
/// the issue detail triage already has, and get their generator from the
/// same agent settings as triage (`applyAgentSettings`). Review tab Guides
/// (PAS-3079) use the same `guideStore` and backend.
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

    /// The backend triage and Guide summaries run on, for a Review tab Guide
    /// made with `settings`, so it doesn't start an agent of its own. Nil
    /// when there is none for these settings (signed out, the sample
    /// workspace, the agent off), and the Guide makes its own.
    func sharedAgentBackend(for settings: AgentSettings) -> (any AgentBackend)? {
        // Settings › Agent may have changed a moment ago; build its backend now.
        applyAgentSettings(agent.settings)
        guard triageSettings == settings.backendConfiguration else {
            return nil
        }
        return agentBackend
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
