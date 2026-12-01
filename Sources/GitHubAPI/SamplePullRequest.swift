import Foundation

/// The fictional Northwind pull request behind the sample workspace's ARC-482.
///
/// It has more than 50 files so the sample shows how the pane handles a big
/// pull request, plus one file of each kind the pane treats specially:
/// renamed, renamed without changes, binary, removed, and a patch GitHub left
/// out for size. Its review threads cover a right-side line, a left-side
/// line, a reply, a whole-file comment and an outdated comment.
public enum SamplePullRequest {
    public static let ref = PullRequestRef(
        owner: "northwind",
        repo: "atlas-sync",
        number: 1287,
        url: sampleURL("https://github.com/northwind/atlas-sync/pull/1287")
    )

    /// Loads the sample after a short pause, like a network round trip.
    public static func load(_ ref: PullRequestRef) async throws -> PullRequestSnapshot {
        try await Task.sleep(for: .milliseconds(250))
        guard ref == Self.ref else {
            throw PullRequestLoadError.notInSample
        }
        return snapshot()
    }

    public static func snapshot(now: Date = Date()) -> PullRequestSnapshot {
        let files = handwrittenFiles + generatedFiles
        return PullRequestSnapshot(
            ref: ref,
            metadata: PullRequestMetadata(
                number: 1287,
                title: "fix: resolve conflicts with vector clocks",
                body: "Replaces last-writer-wins with vector clocks so offline edits merge. Fixes ARC-482.",
                state: .open,
                author: maya,
                headRef: "maya/vector-clocks",
                baseRef: "main",
                headSHA: "9f3c2e1",
                baseSHA: "1a2b3c4",
                url: ref.url,
                additions: files.reduce(0) { $0 + $1.additions },
                deletions: files.reduce(0) { $0 + $1.deletions },
                changedFiles: files.count
            ),
            files: files,
            comments: comments(now: now),
            reviews: [
                PullRequestReview(
                    id: 9001,
                    author: jonas,
                    state: .commented,
                    body: "Looks right overall. Two questions inline.",
                    submittedAt: now.addingTimeInterval(-3600)
                ),
                PullRequestReview(
                    id: 9002,
                    author: priya,
                    state: .changesRequested,
                    body: "The tie-break needs a test before this ships.",
                    submittedAt: now.addingTimeInterval(-1800)
                ),
            ],
            checks: PullRequestChecks(total: 14, passed: 14, failed: 0)
        )
    }

    private static let maya = GitHubUser(login: "maya-chen")
    private static let jonas = GitHubUser(login: "jweber")
    private static let priya = GitHubUser(login: "priya-r")

    private static let resolverPatch = """
    @@ -38,12 +38,18 @@ struct ConflictResolver {
         let local: Record
         let remote: Record

    -    func resolve() -> Record {
    -        // Last writer wins.
    -        local.updatedAt > remote.updatedAt ? local : remote
    +    func resolve() -> Resolution {
    +        switch local.clock.compare(remote.clock) {
    +        case .before:
    +            return .take(remote)
    +        case .after:
    +            return .take(local)
    +        case .concurrent:
    +            return .merge(local.merged(with: remote))
    +        }
         }

         func banner() -> String? {
    -        nil
    +        local.clock.isConcurrent(with: remote.clock) ? "Edited on another device" : nil
         }
     }
    @@ -90,3 +96,3 @@ extension ConflictResolver {
         static let empty = ConflictResolver(local: .empty, remote: .empty)
    -    static let maxRetries = 3
    +    static let maxRetries = 5
     }
    \\ No newline at end of file
    """

    private static let clockPatch = """
    @@ -0,0 +1,14 @@
    +/// A vector clock: one counter per device.
    +struct VectorClock: Codable, Equatable {
    +    var counters: [DeviceID: Int] = [:]
    +
    +    func compare(_ other: VectorClock) -> Ordering {
    +        let devices = Set(counters.keys).union(other.counters.keys)
    +        let behind = devices.contains { counters[$0, default: 0] < other.counters[$0, default: 0] }
    +        let ahead = devices.contains { counters[$0, default: 0] > other.counters[$0, default: 0] }
    +        if behind && ahead { return .concurrent }
    +        if behind { return .before }
    +        if ahead { return .after }
    +        return .equal
    +    }
    +}
    """

    private static let clockTestsPatch = """
    @@ -0,0 +1,13 @@
    +import Testing
    +
    +struct VectorClockTests {
    +    @Test func concurrentEditsCompareAsConcurrent() {
    +        let local = VectorClock(counters: ["mac": 2, "phone": 1])
    +        let remote = VectorClock(counters: ["mac": 1, "phone": 2])
    +        #expect(local.compare(remote) == .concurrent)
    +    }
    +
    +    @Test func aClockIsEqualToItself() {
    +        #expect(VectorClock().compare(VectorClock()) == .equal)
    +    }
    +}
    """

    private static let handwrittenFiles: [PullRequestFile] = [
        PullRequestFile(
            filename: "Sources/Sync/ConflictResolver.swift",
            status: "modified",
            additions: 11,
            deletions: 5,
            patch: resolverPatch,
            sha: "a1"
        ),
        PullRequestFile(
            filename: "Sources/Sync/VectorClock.swift",
            status: "added",
            additions: 14,
            deletions: 0,
            patch: clockPatch,
            sha: "a2"
        ),
        PullRequestFile(
            filename: "Sources/Sync/Clock/LamportCounter.swift",
            status: "renamed",
            additions: 1,
            deletions: 1,
            patch: """
            @@ -1,3 +1,3 @@
            -/// Per-record Lamport counter.
            +/// Per-record Lamport counter, kept for migration.
             struct LamportCounter {
                 var value: Int
            """,
            previousFilename: "Sources/Sync/LamportCounter.swift",
            sha: "a3"
        ),
        PullRequestFile(
            filename: "Sources/Sync/Legacy/LastWriterWins.swift",
            status: "renamed",
            additions: 0,
            deletions: 0,
            patch: nil,
            previousFilename: "Sources/Sync/LastWriterWins.swift",
            sha: "a4"
        ),
        PullRequestFile(
            filename: "Resources/conflict-banner@2x.png",
            status: "added",
            additions: 0,
            deletions: 0,
            patch: nil,
            sha: "a5"
        ),
        PullRequestFile(
            filename: "Sources/Sync/SyncTimestamp.swift",
            status: "removed",
            additions: 0,
            deletions: 3,
            patch: "@@ -1,3 +0,0 @@\n-struct SyncTimestamp {\n-    var updatedAt: Date\n-}\n",
            sha: "a6"
        ),
        PullRequestFile(
            filename: "Tests/SyncTests/VectorClockTests.swift",
            status: "added",
            additions: 13,
            deletions: 0,
            patch: clockTestsPatch,
            sha: "a8"
        ),
        PullRequestFile(
            filename: "Tests/Fixtures/conflicts.json",
            status: "modified",
            additions: 4200,
            deletions: 3900,
            patch: nil,
            sha: "a7"
        ),
    ]

    /// Call sites updated for the new `Resolution` type, enough to push the
    /// sample past 50 files.
    private static let generatedFiles: [PullRequestFile] = (1 ... 52).map { index in
        let name = String(format: "Feature%02d", index)
        let patch = """
        @@ -\(index * 3),6 +\(index * 3),7 @@ final class \(name)Store {
             func save(_ record: Record) async throws {
                 let remote = try await api.fetch(record.id)
        -        let winner = ConflictResolver(local: record, remote: remote).resolve()
        +        let resolution = ConflictResolver(local: record, remote: remote).resolve()
        +        let winner = resolution.record
                 try await api.push(winner)
                 cache[record.id] = winner
             }
        """
        return PullRequestFile(
            filename: "Sources/Features/\(name)/\(name)Store.swift",
            status: "modified",
            additions: 2,
            deletions: 1,
            patch: patch,
            sha: "g\(index)"
        )
    }

    private static func comments(now: Date) -> [ReviewComment] {
        let resolver = "Sources/Sync/ConflictResolver.swift"
        return [
            ReviewComment(
                id: 501,
                path: resolver,
                line: 42,
                side: .right,
                author: jonas,
                body: "Does `.concurrent` also cover equal clocks from two devices?",
                createdAt: now.addingTimeInterval(-3700)
            ),
            ReviewComment(
                id: 502,
                inReplyToID: 501,
                path: resolver,
                line: 42,
                side: .right,
                author: maya,
                body: "Equal clocks compare as `.equal` and fall through to `.take(local)`.",
                createdAt: now.addingTimeInterval(-3400)
            ),
            ReviewComment(
                id: 503,
                path: resolver,
                line: 42,
                side: .left,
                author: priya,
                body: "Nice to see this comment go.",
                createdAt: now.addingTimeInterval(-1900)
            ),
            ReviewComment(
                id: 504,
                path: "Sources/Sync/VectorClock.swift",
                line: nil,
                side: nil,
                subjectType: "file",
                author: priya,
                body: "Please add a test for the tie-break before this ships.",
                createdAt: now.addingTimeInterval(-1850)
            ),
            ReviewComment(
                id: 505,
                path: resolver,
                line: nil,
                originalLine: 40,
                side: .right,
                author: jonas,
                body: "Typo in the doc comment.",
                createdAt: now.addingTimeInterval(-7200)
            ),
        ]
    }

    private static func sampleURL(_ string: String) -> URL {
        guard let url = URL(string: string) else {
            preconditionFailure("Invalid sample URL \(string)")
        }
        return url
    }
}
