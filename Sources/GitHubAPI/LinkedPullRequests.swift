import Foundation
import LinUICore

public extension PullRequestRef {
    /// The pull request behind an issue's GitHub attachment. Linear stores a
    /// linked PR with the URL `https://github.com/{owner}/{repo}/pull/{number}`.
    /// When the URL has another shape, the attachment's `owner/repo`
    /// metadata and number are used. Nil when neither names a repository.
    init?(linked pullRequest: LinkedPullRequest) {
        if let ref = PullRequestURLParser.parse(pullRequest.url) {
            self = ref
            return
        }
        let parts = pullRequest.repository?.split(separator: "/").map(String.init) ?? []
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            return nil
        }
        self.init(key: PullRequestKey(owner: parts[0], repo: parts[1], number: pullRequest.number))
    }
}
