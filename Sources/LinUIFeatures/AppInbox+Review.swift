import Foundation
import GitHubAPI
import LinearAPI
import LinUIAgent
import LinUICore

extension AppInbox {
    func sharedAgentBackend(for settings: AgentSettings) -> (any AgentBackend)? {
        // Settings › Agent may have changed a moment ago; build its backend now.
        applyAgentSettings(agent.settings)
        guard backendSettings == settings.backendConfiguration else {
            return nil
        }
        return agentBackend
    }

    func liveReviewBadges(
        for controller: InboxController
    ) -> ReviewSuggestionBadgeStore {
        let client = githubTokens.map {
            PullRequestReviewClient(transport: GitHubAuthorizedTransport(
                tokenStore: $0,
                base: URLSessionTransport()
            ))
        }
        return ReviewSuggestionBadgeStore(
            inbox: controller,
            store: reviewSuggestionStore,
            issueDetails: { [weak self] in self?.snapshot?.issues[$0] },
            head: { ref in try? await client?.headSHA(of: ref) }
        )
    }
}
