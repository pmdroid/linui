import Foundation
import GitHubAPI

/// What a review suggestion is made from besides the diff: loaded only
/// when the agent is asked.
public struct ReviewSuggestionContext: Equatable, Sendable {
    public var commits: [PullRequestCommit]

    public init(commits: [PullRequestCommit] = []) {
        self.commits = commits
    }
}

/// Remembers which head's suggestion was put in the composer on its own,
/// so a reopened review (or one already submitted) isn't filled in again.
/// Keys start with `account.`, so sign-out deletes them.
public struct ReviewSuggestionApplyMarks {
    public static let keyPrefix = "account.github.reviewSuggestionApplied."
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func appliedHead(for ref: PullRequestRef) -> String? {
        defaults.string(forKey: key(for: ref))
    }

    public func markApplied(_ head: String, for ref: PullRequestRef) {
        defaults.set(head, forKey: key(for: ref))
    }

    private func key(for ref: PullRequestRef) -> String {
        "\(Self.keyPrefix)\(ref.owner)/\(ref.repo)#\(ref.number)"
    }
}
