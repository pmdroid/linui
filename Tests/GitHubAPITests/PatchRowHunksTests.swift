import Foundation
@testable import GitHubAPI
import Testing

/// One hunk's rows out of a file's rows, as the Guide tab shows them inline.
struct PatchRowHunksTests {
    private func resolver() throws -> PullRequestFileDiff {
        let diff = PullRequestDiff(SamplePullRequest
            .snapshot(now: Date(timeIntervalSince1970: 1_800_000_000)))
        return try #require(diff.files.first { $0.id == "Sources/Sync/ConflictResolver.swift" })
    }

    @Test(arguments: DiffLayout.allCases)
    func eachHunkGetsItsHeaderAndLinesUpToTheNextHunk(layout: DiffLayout) throws {
        let file = try resolver()
        let rows = file.rows(for: layout)

        let first = PatchRow.rows(inHunk: 0, of: rows)
        let second = PatchRow.rows(inHunk: 1, of: rows)

        #expect(first.first?.content == .hunk("@@ -38,12 +38,18 @@ struct ConflictResolver {"))
        #expect(second.first?.content == .hunk("@@ -90,3 +96,3 @@ extension ConflictResolver {"))
        #expect(first.dropFirst().allSatisfy { !$0.isHunkHeader })
        #expect(first.count + second.count == rows.count)
        #expect(PatchRow.rows(inHunk: 2, of: rows).isEmpty)
    }

    @Test func threadsAndDraftsStayUnderTheirLine() throws {
        let file = try resolver()
        let draft = DraftReviewComment(
            id: UUID(),
            path: file.id,
            anchor: PatchAnchor(side: .right, line: 97),
            body: "Why 5?"
        )
        let rows = file.rows(for: .unified, drafts: [draft], composing: PatchAnchor(side: .right, line: 42))

        let first = PatchRow.rows(inHunk: 0, of: rows)
        let second = PatchRow.rows(inHunk: 1, of: rows)

        #expect(first.contains {
            if case .thread = $0.content {
                true
            } else {
                false
            }
        })
        #expect(first.contains { $0.content == .composer(PatchAnchor(side: .right, line: 42)) })
        #expect(second.contains { $0.content == .draft(draft) })
    }
}
