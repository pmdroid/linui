import Foundation
@testable import GitHubAPI
import Testing

/// Builds a one-file diff from a patch, with optional existing threads.
func reviewTestDiff(
    patch: String,
    path: String = "Sources/A.swift",
    comments: [ReviewComment] = [],
    headSHA: String? = "head1"
) -> PullRequestDiff {
    PullRequestDiff(PullRequestSnapshot(
        ref: SamplePullRequest.ref,
        metadata: PullRequestMetadata(
            number: 1287,
            title: "t",
            state: .open,
            author: .ghost,
            headRef: "h",
            baseRef: "b",
            headSHA: headSHA
        ),
        files: [PullRequestFile(
            filename: path,
            status: "modified",
            additions: 3,
            deletions: 2,
            patch: patch
        )],
        comments: comments,
        reviews: []
    ))
}

/// Old lines 40-43, new lines 40-44: a context line, two deletions paired
/// with three additions, and a closing context line.
let reviewTestPatch = "@@ -40,4 +40,5 @@\n context40\n-old41\n-old42\n+new41\n+new42\n+new43\n context43"

struct CommentAnchorMappingTests {
    private let lines = PatchParser.parse(reviewTestPatch)[0].lines

    private func line(_ text: String) throws -> PatchLine {
        try #require(lines.first { $0.text == text })
    }

    @Test func unifiedViewCommentsOnTheHeadExceptForDeletions() throws {
        #expect(try line("new42").commentAnchor(in: .unified) == PatchAnchor(side: .right, line: 42))
        #expect(try line("old41").commentAnchor(in: .unified) == PatchAnchor(side: .left, line: 41))
        // A context line is on both sides; GitHub's unified view comments on
        // the head line.
        #expect(try line("context43").commentAnchor(in: .unified) == PatchAnchor(side: .right, line: 44))
        #expect(try line("context40").commentAnchor(in: .unified) == PatchAnchor(side: .right, line: 40))
    }

    @Test func splitViewHalvesPickTheirSide() throws {
        let context = try line("context43")
        #expect(context.commentAnchor(in: .left) == PatchAnchor(side: .left, line: 43))
        #expect(context.commentAnchor(in: .right) == PatchAnchor(side: .right, line: 44))
        #expect(try line("old42").commentAnchor(in: .left) == PatchAnchor(side: .left, line: 42))
        #expect(try line("new43").commentAnchor(in: .right) == PatchAnchor(side: .right, line: 43))
    }

    @Test func aLineHasNoAnchorOnTheHalfItIsNotOn() throws {
        #expect(try line("old41").commentAnchor(in: .right) == nil)
        #expect(try line("new41").commentAnchor(in: .left) == nil)
    }

    /// Every anchor a click produces is one GitHub accepts: it is in the
    /// diff, and it round-trips to the line that was clicked.
    @Test func everyClickableAnchorIsInTheDiffInBothLayouts() {
        let file = reviewTestDiff(patch: reviewTestPatch).files[0]
        for line in lines {
            for column in [DiffColumn.unified, .left, .right] {
                guard let anchor = line.commentAnchor(in: column) else {
                    continue
                }
                #expect(file.contains(anchor))
                #expect(line.anchors.contains(anchor))
            }
        }
        #expect(!file.contains(PatchAnchor(side: .right, line: 45)))
        #expect(!file.contains(PatchAnchor(side: .left, line: 44)))
    }
}

struct DraftRowPlacementTests {
    private let path = "Sources/A.swift"

    private func draft(_ side: DiffSide, _ line: Int, path: String? = nil) -> DraftReviewComment {
        DraftReviewComment(
            path: path ?? self.path,
            anchor: PatchAnchor(side: side, line: line),
            body: "d\(line)"
        )
    }

    /// The row each draft or editor follows, as "after <line text>".
    private func placement(_ rows: [PatchRow]) -> [String] {
        var result: [String] = []
        var lastLine = ""
        for row in rows {
            switch row.content {
            case let .line(line):
                lastLine = line.text
            case let .pair(left, right):
                lastLine = "\(left?.text ?? "-")|\(right?.text ?? "-")"
            case let .draft(draft):
                result.append("\(draft.body) after \(lastLine)")
            case let .composer(anchor):
                result.append("editor \(anchor.side.rawValue)\(anchor.line) after \(lastLine)")
            case .thread:
                result.append("thread after \(lastLine)")
            case .hunk:
                lastLine = ""
            }
        }
        return result
    }

    @Test func unifiedDraftsFollowTheirLineAndItsThreads() {
        let existing = ReviewComment(
            id: 7,
            path: path,
            line: 42,
            side: .right,
            author: .ghost,
            body: "x",
            createdAt: Date()
        )
        let file = reviewTestDiff(patch: reviewTestPatch, comments: [existing]).files[0]
        let rows = file.rows(
            for: .unified,
            drafts: [
                draft(.right, 42),
                draft(.left, 41),
                draft(.right, 44),
                draft(.right, 3, path: "Other.swift"),
            ],
            composing: PatchAnchor(side: .right, line: 40)
        )
        #expect(placement(rows) == [
            "editor RIGHT40 after context40",
            "d41 after old41",
            "thread after new42",
            "d42 after new42",
            "d44 after context43",
        ])
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test func splitDraftsFollowThePairOfEitherHalf() {
        let file = reviewTestDiff(patch: reviewTestPatch).files[0]
        let rows = file.rows(
            for: .split,
            drafts: [draft(.left, 42), draft(.right, 42), draft(.left, 43), draft(.right, 43)],
            composing: PatchAnchor(side: .right, line: 44)
        )
        #expect(placement(rows) == [
            "d42 after old42|new42",
            "d42 after old42|new42",
            "d43 after -|new43",
            "d43 after context43|context43",
            "editor RIGHT44 after context43|context43",
        ])
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test func noDraftsLeavesTheRowsAlone() {
        let file = reviewTestDiff(patch: reviewTestPatch).files[0]
        #expect(file.rows(for: .split, drafts: []) == file.splitRows)
        #expect(file.rows(for: .unified, drafts: [draft(.right, 99)]) == file.unifiedRows)
    }

    @Test func listsDraftsWhoseLineLeftTheDiff() {
        let diff = reviewTestDiff(patch: reviewTestPatch)
        let kept = draft(.left, 41)
        let gone = draft(.right, 99)
        let otherFile = draft(.right, 41, path: "Removed.swift")
        #expect(diff.unplacedComments([kept, gone, otherFile]) == [gone, otherFile])
    }
}

struct ReviewDraftStoreTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "linui.tests.drafts.\(UUID().uuidString)") ?? .standard
    }

    @Test func savesAndLoadsPerPullRequestUnderAnAccountKey() {
        let defaults = defaults()
        let store = ReviewDraftStore(defaults: defaults)
        let ref = SamplePullRequest.ref
        let draft = PullRequestReviewDraft(
            summary: "Looks good",
            comments: [DraftReviewComment(
                path: "a.swift",
                anchor: PatchAnchor(side: .left, line: 3),
                body: "why?",
                createdAt: Date(timeIntervalSince1970: 1_000_000)
            )],
            replies: [DraftThreadReply(threadID: 501, path: "a.swift", body: "agreed")]
        )
        store.save(draft, for: ref)
        #expect(store.key(for: ref).hasPrefix("account."))
        #expect(ReviewDraftStore(defaults: defaults).draft(for: ref) == draft)
        let other = PullRequestRef(key: .init(owner: "northwind", repo: "atlas-sync", number: 1))
        #expect(store.draft(for: other) == PullRequestReviewDraft())
    }

    @Test func anEmptyDraftRemovesTheEntry() {
        let defaults = defaults()
        let store = ReviewDraftStore(defaults: defaults)
        store.save(PullRequestReviewDraft(summary: "x"), for: SamplePullRequest.ref)
        store.save(PullRequestReviewDraft(summary: "  \n"), for: SamplePullRequest.ref)
        #expect(defaults.object(forKey: store.key(for: SamplePullRequest.ref)) == nil)
    }

    @Test func anUnreadableEntryReadsAsEmpty() {
        let defaults = defaults()
        let store = ReviewDraftStore(defaults: defaults)
        defaults.set(Data("nope".utf8), forKey: store.key(for: SamplePullRequest.ref))
        #expect(store.draft(for: SamplePullRequest.ref) == PullRequestReviewDraft())
    }
}
