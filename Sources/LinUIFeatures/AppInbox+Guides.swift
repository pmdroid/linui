import Foundation
import GitHubAPI
import LinearAPI
import LinUIAgent
import LinUICore

extension AppInbox {
    func liveGuides(for controller: InboxController) -> GuideSummaryCoordinator {
        let guides = GuideSummaryCoordinator(
            inbox: controller,
            store: guideStore,
            suggestionStore: reviewSuggestionStore,
            source: githubTokens.map(Self.guideSource)
        )
        let cachedIssues = snapshot?.issues ?? [:]
        guides.issueDetails = { cachedIssues[$0] }
        return guides
    }

    /// The backend shared with inbox Guide summaries, for a Review tab Guide
    /// made with `settings`, so it doesn't start an agent of its own. Nil
    /// when there is none for these settings (signed out, the sample
    /// workspace, the agent off), and the Guide makes its own.
    func sharedAgentBackend(for settings: AgentSettings) -> (any AgentBackend)? {
        // Settings › Agent may have changed a moment ago; build its backend now.
        applyAgentSettings(agent.settings)
        guard backendSettings == settings.backendConfiguration else {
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
