import Foundation
import GitHubAPI

/// The review suggestion the sample workspace shows for `SamplePullRequest`
/// (ARC-482), so the card works offline without an agent. It is the JSON an
/// agent would write, checked by `ReviewSuggestionValidator` like a real
/// reply. `Tests/LinUIAgentTests/Fixtures/suggestion-sample-pr.json` is
/// the same JSON.
public enum SampleReviewSuggestion {
    /// The sample suggestion checked against `diff`, or nil when `diff`
    /// isn't the sample pull request.
    public static func suggestion(for diff: PullRequestDiff) -> ReviewSuggestion? {
        guard diff.ref == SamplePullRequest.ref else {
            return nil
        }
        return try? ReviewSuggestionValidator.validate(json, diff: diff)
    }

    public static let json: JSONValue = [
        "confidence": "high",
        "rationale": "The concurrent path merges both edits. One question remains about the retry limit.",
        "body": .string(body),
        "comments": [
            [
                "path": "Sources/Sync/ConflictResolver.swift",
                "severity": "nit",
                "summary": "Explain why equal clocks take the concurrent path.",
                "line": 47,
                "side": "RIGHT",
                "body": "Equal clocks still go through .concurrent; a one-line comment would help the next reader.",
            ],
            [
                "path": "Sources/Sync/ConflictResolver.swift",
                "severity": "question",
                "summary": "Is the increase to five retries intentional?",
                "line": 97,
                "side": "RIGHT",
                "body": "maxRetries goes from 3 to 5 here. Intended? It isn't in the description.",
            ],
        ],
    ]

    private static let body = "Looks right. Concurrent clocks now merge instead of one side winning, which is "
        + "what ARC-482 asks for. Is the increase to five retries intentional?"
}
