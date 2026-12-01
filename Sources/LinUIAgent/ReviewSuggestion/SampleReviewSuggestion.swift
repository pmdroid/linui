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
        "verdict": "approve",
        "confidence": "high",
        "rationale": "Clean swap to clock ordering; the concurrent path merges instead of dropping an edit.",
        "body": .string(body),
        "comments": [
            [
                "path": "Sources/Sync/ConflictResolver.swift",
                "line": 47,
                "side": "RIGHT",
                "body": "Equal clocks still go through .concurrent; a one-line comment would help the next reader.",
            ],
            [
                "path": "Sources/Sync/ConflictResolver.swift",
                "line": 97,
                "side": "RIGHT",
                "body": "maxRetries goes from 3 to 5 here. Intended? It isn't in the description.",
            ],
        ],
    ]

    private static let body = "Looks right. Concurrent clocks now merge instead of one side winning, which is "
        + "what ARC-482 asks for. Approving."
}
