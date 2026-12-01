import GitHubAPI
import LinearAPI
import LinUICore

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
