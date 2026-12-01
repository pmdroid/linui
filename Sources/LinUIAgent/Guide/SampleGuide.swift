import Foundation
import GitHubAPI

/// The Guide the sample workspace shows for `SamplePullRequest` (ARC-482),
/// so the Guide tab works offline without an agent. It is the agent's JSON
/// for that pull request, checked by `GuideValidator` like a real reply.
/// `Tests/LinUIAgentTests/Fixtures/guide-sample-pr.json` is the same JSON.
public enum SampleGuide {
    /// The sample Guide checked against `diff`, or nil when `diff` isn't the
    /// sample pull request.
    public static func guide(for diff: PullRequestDiff) -> Guide? {
        guard diff.ref == SamplePullRequest.ref else {
            return nil
        }
        return try? GuideValidator.validate(json, files: diff.files)
    }

    /// What the agent would have written.
    public static var json: JSONValue {
        [
            "overview": .string(overview),
            "sections": .array(sections),
            "risks": [
                [
                    "note": "maxRetries goes from 3 to 5 in the same change, which isn't mentioned in the description.",
                    "refs": [["path": "Sources/Sync/ConflictResolver.swift", "hunk": 1]],
                ],
                [
                    "note": "The tie-break between equal clocks from two devices has no test.",
                    "refs": [["path": "Sources/Sync/VectorClock.swift", "hunk": 0]],
                ],
            ],
            "readingOrder": ["vector-clocks", "legacy-clocks", "call-sites", "clock-tests", "fixtures"],
        ]
    }

    private static let overview = "Replaces last-writer-wins conflict resolution with vector clocks, so edits "
        + "made offline on two devices merge instead of one silently overwriting the other. Every store now "
        + "unwraps the new Resolution type, and the old timestamp types move out of the way."

    private static var sections: [JSONValue] {
        [
            section(
                id: "vector-clocks",
                kind: "core",
                title: "Vector clocks decide which edit wins",
                explanation: "ConflictResolver compares per-device vector clocks: an edit that happened before "
                    + "the other is replaced, and concurrent edits are merged and flagged with a banner. "
                    + "VectorClock is the new type that does the comparison.",
                collapsed: false,
                files: [
                    ["path": "Sources/Sync/VectorClock.swift"],
                    ["path": "Sources/Sync/ConflictResolver.swift", "hunks": [0, 1]],
                ]
            ),
            section(
                id: "call-sites",
                kind: "supporting",
                title: "Stores unwrap the new Resolution",
                explanation: "resolve() now returns a Resolution instead of a Record, so every feature store "
                    +
                    "reads the record out of it before pushing. The change is the same two lines in each store.",
                collapsed: true,
                files: (1 ... 52).map { index in
                    let name = String(format: "Feature%02d", index)
                    return ["path": .string("Sources/Features/\(name)/\(name)Store.swift")]
                }
            ),
            section(
                id: "legacy-clocks",
                kind: "supporting",
                title: "Timestamp-based types retire",
                explanation: "LamportCounter and LastWriterWins move into Legacy folders for the data "
                    + "migration, SyncTimestamp is deleted, and the conflict banner gets its image.",
                collapsed: false,
                files: [
                    ["path": "Sources/Sync/Clock/LamportCounter.swift"],
                    ["path": "Sources/Sync/Legacy/LastWriterWins.swift"],
                    ["path": "Sources/Sync/SyncTimestamp.swift"],
                    ["path": "Resources/conflict-banner@2x.png"],
                ]
            ),
            section(
                id: "clock-tests",
                kind: "tests",
                title: "Concurrent and equal clocks are covered",
                explanation: "New tests compare two clocks edited on different devices, which must come out "
                    + "concurrent, and a clock with itself, which must come out equal.",
                collapsed: true,
                files: [["path": "Tests/SyncTests/VectorClockTests.swift"]]
            ),
            section(
                id: "fixtures",
                kind: "generated",
                title: "Recorded conflict fixtures",
                explanation: "The recorded conflicts were regenerated with vector clocks. GitHub doesn't show "
                    + "this diff; skim it on GitHub if at all.",
                collapsed: true,
                files: [["path": "Tests/Fixtures/conflicts.json"]]
            ),
        ]
    }

    private static func section(
        id: String,
        kind: String,
        title: String,
        explanation: String,
        collapsed: Bool,
        files: [JSONValue]
    ) -> JSONValue {
        [
            "id": .string(id),
            "kind": .string(kind),
            "title": .string(title),
            "explanation": .string(explanation),
            "collapsedByDefault": .bool(collapsed),
            "files": .array(files),
        ]
    }
}
