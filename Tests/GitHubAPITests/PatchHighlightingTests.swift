import Foundation
@testable import GitHubAPI
import LinUICore
import Testing

struct PatchHighlightingTests {
    /// Two hunks. The first opens a block comment on a deleted line, which
    /// must not color the added lines; the second is plain code.
    private let patch = """
    @@ -1,3 +1,3 @@ struct Resolver {
     let name = "a"
    -/* old
    +let count = 1
     func run() {}
    @@ -20,1 +20,2 @@
     return value
    +// note
    \\ No newline at end of file
    """
    private let path = "Sources/Resolver.swift"

    private func diff(
        patch: String? = nil,
        comments: [ReviewComment] = [],
        baseSHA: String? = "1a2b3c4",
        headSHA: String? = "9f3c2e1"
    ) -> PullRequestDiff {
        let file = PullRequestFile(
            filename: path,
            status: "modified",
            additions: 2,
            deletions: 1,
            patch: patch ?? self.patch
        )
        return PullRequestDiff(PullRequestSnapshot(
            ref: SamplePullRequest.ref,
            metadata: PullRequestMetadata(
                number: 1287,
                title: "t",
                state: .open,
                author: .ghost,
                headRef: "feature",
                baseRef: "main",
                headSHA: headSHA,
                baseSHA: baseSHA
            ),
            files: [file],
            comments: comments,
            reviews: []
        ))
    }

    private func highlight(_ file: PullRequestFileDiff) -> HighlightedDiff {
        HighlightedDiff(
            language: .swift,
            lines: DiffHighlighter.highlight(file.highlightSource.lines, language: .swift)
        )
    }

    @Test func sourceKeepsHunkHeadersAndPatchOrder() throws {
        let file = try #require(diff().files.first)
        let source = file.highlightSource
        #expect(source.lines.map(\.kind) == [
            .hunkHeader, .context, .deletion, .addition, .context,
            .hunkHeader, .context, .addition,
        ])
        #expect(source.lines.map(\.text) == [
            "@@ -1,3 +1,3 @@ struct Resolver {", "let name = \"a\"", "/* old", "let count = 1",
            "func run() {}",
            "@@ -20,1 +20,2 @@", "return value", "// note",
        ])
        let patchLines = file.content.hunks.flatMap(\.lines)
        #expect(patchLines.count == 6)
        for line in patchLines {
            let index = try #require(source.index(of: line.id))
            #expect(source.lines[index].text == line.text)
            #expect(source.lines[index].kind == DiffLineKind(line.kind))
        }
    }

    @Test func matchesDiffSourceLinesParsedFromThePatch() throws {
        let file = try #require(diff().files.first)
        let parsed = DiffSourceLine.lines(fromPatch: patch).filter { $0.kind != .note }
        #expect(file.highlightSource.lines == parsed)
    }

    @Test func unifiedRowsGetTheirOwnColoredLine() throws {
        let file = try #require(diff().files.first)
        let colored = highlight(file)
        for row in file.unifiedRows {
            let lines = file.highlightSource.highlighted(row, in: colored)
            #expect(lines.count == row.patchLines.count)
            for line in row.patchLines {
                #expect(lines[line.id]?.text == line.text)
            }
        }
        let added = try #require(file.content.hunks[0].lines.first { $0.kind == .addition })
        let tokens = try #require(file.highlightSource.highlighted(added.id, in: colored)).tokens
        #expect(tokens.first == HighlightToken(kind: .keyword, text: "let"))
    }

    @Test func splitPairsColorEachSideFromItsOwnStream() throws {
        let file = try #require(diff().files.first)
        let colored = highlight(file)
        let pair = try #require(file.splitRows.first { row in
            if case let .pair(left, right) = row.content {
                return left?.kind == .deletion && right?.kind == .addition
            }
            return false
        })
        guard case let .pair(left?, right?) = pair.content else {
            Issue.record("expected a changed pair")
            return
        }
        let lines = file.highlightSource.highlighted(pair, in: colored)
        #expect(lines[left.id]?.tokens.map(\.kind) == [.comment])
        // The block comment opened on the deleted line stays on the old side.
        #expect(lines[right.id]?.tokens.first?.kind == .keyword)
        let after = try #require(file.content.hunks[0].lines.last)
        #expect(file.highlightSource.highlighted(after.id, in: colored)?.tokens.first?.kind == .keyword)
    }

    @Test func threadAndHunkRowsHaveNoColoredLines() throws {
        let comment = ReviewComment(
            id: 7,
            path: path,
            line: 2,
            side: .right,
            subjectType: "line",
            author: GitHubUser(login: "u"),
            body: "b",
            createdAt: Date(timeIntervalSince1970: 0)
        )
        let file = try #require(diff(comments: [comment]).files.first)
        let colored = highlight(file)
        let threadRow = try #require(file.unifiedRows
            .first {
                if case .thread = $0.content {
                    true
                } else {
                    false
                }
            })
        #expect(file.highlightSource.highlighted(threadRow, in: colored).isEmpty)
        #expect(file.highlightSource.highlighted(file.unifiedRows[0], in: colored).isEmpty)
        // The thread still follows the line it was written on.
        let threadIndex = try #require(file.unifiedRows.firstIndex(of: threadRow))
        guard case let .line(anchor) = file.unifiedRows[threadIndex - 1].content else {
            Issue.record("thread is not under a line")
            return
        }
        #expect(anchor.newLine == 2)
    }

    @Test func ignoresAResultForOtherLines() throws {
        let file = try #require(diff().files.first)
        let stale = HighlightedDiff(language: .swift, lines: [.plain("x")])
        let line = try #require(file.content.hunks.first?.lines.first)
        #expect(file.highlightSource.highlighted(line.id, in: stale) == nil)
        #expect(file.highlightSource.highlighted(file.unifiedRows[1], in: nil).isEmpty)
    }

    @Test func filesWithoutHunksHaveAnEmptySource() throws {
        let file = try #require(diff(patch: "").files.first)
        #expect(file.highlightSource.isEmpty)
        #expect(file.highlightSource.lines.isEmpty)
    }

    @Test func revisionUsesBaseAndHeadCommits() throws {
        let pull = diff()
        let file = try #require(pull.files.first)
        #expect(pull.highlightRevision == "1a2b3c4...9f3c2e1")
        #expect(pull.highlightKey(for: file) == HighlightKey(revision: "1a2b3c4...9f3c2e1", path: path))
        let noSHAs = diff(baseSHA: nil, headSHA: nil)
        #expect(noSHAs.highlightRevision == "northwind/atlas-sync#1287:main...feature")
    }

    @Test func decodesTheBaseCommit() throws {
        let pull = try PullRequestDetailsDecoder.metadata(fixture("pull.json"))
        #expect(pull.baseSHA == "1a2b3c4")
        #expect(SamplePullRequest.snapshot().metadata.baseSHA != nil)
    }
}
