import GitHubAPI
import LinearAPI
import LinUICore
import Observation

extension ReviewQueueSync {
    /// Polls GitHub with the connected account and looks up linked issues in
    /// Linear. Without a GitHub account each poll ends in `.notConnected`, and
    /// the Reviews bucket shows the connect prompt.
    static func live(github: GitHubTokenStore, linear: TokenStore) -> ReviewQueueSync {
        ReviewQueueSync(
            fetcher: GitHubReviewClient(
                transport: GitHubAuthorizedTransport(tokenStore: github, base: URLSessionTransport())
            ),
            linker: LinearPullRequestLinker(
                transport: AuthorizedTransport(tokenStore: linear, base: URLSessionTransport())
            ),
            seenStore: UserDefaultsReviewSeenStore()
        )
    }
}

extension AppInbox {
    func followReviewConnection() {
        guard let githubConnection else {
            return
        }
        let login = githubConnection.account?.login
        withObservationTracking {
            _ = githubConnection.account?.login
        } onChange: { [weak self, weak githubConnection] in
            Task { @MainActor in
                self?.followReviewConnection()
                if githubConnection?.account?.login != login {
                    self?.restartReviewPolling()
                }
            }
        }
    }

    func restartReviewPolling() {
        let previous = reviewPollTask
        previous?.cancel()
        guard let reviewSync else {
            return
        }
        reviewPollTask = Task {
            await previous?.value
            guard !Task.isCancelled else {
                return
            }
            await reviewSync.run()
        }
    }

    func makeReviewSync(for workspace: LinearWorkspaces.Workspace) -> ReviewQueueSync? {
        githubTokens.map { ReviewQueueSync.live(github: $0, linear: workspace.tokenStore) }
    }
}
