import Foundation
@testable import GitHubAPI
import Testing

struct PatchParserTests {
    @Test func numbersContextAdditionsAndDeletionsPerSide() throws {
        let patch = "@@ -10,3 +10,4 @@ func run() {\n let a = 1\n-let b = 2\n+let b = 3\n+let c = 4\n let d = 5\n"
        let hunks = PatchParser.parse(patch)
        let hunk = try #require(hunks.first)
        #expect(hunks.count == 1)
        #expect(hunk.header == "@@ -10,3 +10,4 @@ func run() {")
        #expect(hunk.oldStart == 10)
        #expect(hunk.oldCount == 3)
        #expect(hunk.newStart == 10)
        #expect(hunk.newCount == 4)
        #expect(hunk.lines.map(\.kind) == [.context, .deletion, .addition, .addition, .context])
        #expect(hunk.lines.map(\.text) == ["let a = 1", "let b = 2", "let b = 3", "let c = 4", "let d = 5"])
        #expect(hunk.lines.map(\.oldLine) == [10, 11, nil, nil, 12])
        #expect(hunk.lines.map(\.newLine) == [10, nil, 11, 12, 13])
        #expect(hunk.lines.map(\.id) == [0, 1, 2, 3, 4])
    }

    @Test func trailingNewlineIsNotALineEvenWhenCountsAreOff() throws {
        let hunk = try #require(PatchParser.parse("@@ -1,5 +1,5 @@\n a\n-b\n+c\n").first)
        #expect(hunk.lines.map(\.kind) == [.context, .deletion, .addition])
    }

    @Test func readsSeveralHunksAndKeepsLineIDsUnique() {
        let patch = "@@ -1,2 +1,2 @@\n-a\n+b\n c\n@@ -40,2 +40,3 @@ section\n x\n+y\n z"
        let hunks = PatchParser.parse(patch)
        #expect(hunks.count == 2)
        #expect(hunks.map(\.id) == [0, 1])
        #expect(hunks[1].lines.map(\.id) == [3, 4, 5])
        #expect(hunks[1].lines.map(\.newLine) == [40, 41, 42])
        #expect(hunks[1].lines.map(\.oldLine) == [40, nil, 41])
    }

    @Test func headerWithoutCountsMeansOneLine() throws {
        let hunk = try #require(PatchParser.parse("@@ -3 +3 @@\n-old\n+new").first)
        #expect(hunk.oldCount == 1)
        #expect(hunk.newCount == 1)
        #expect(hunk.lines.map(\.oldLine) == [3, nil])
        #expect(hunk.lines.map(\.newLine) == [nil, 3])
    }

    @Test func newFileStartsAtZeroOnTheBaseSide() throws {
        let hunk = try #require(PatchParser.parse("@@ -0,0 +1,2 @@\n+one\n+two").first)
        #expect(hunk.oldStart == 0)
        #expect(hunk.lines.map(\.newLine) == [1, 2])
        #expect(hunk.lines.allSatisfy { $0.oldLine == nil })
    }

    @Test func marksNoNewlineAtEndOnThePrecedingLine() throws {
        let patch = "@@ -1,1 +1,1 @@\n-old\n\\ No newline at end of file\n+new\n\\ No newline at end of file"
        let hunk = try #require(PatchParser.parse(patch).first)
        #expect(hunk.lines.count == 2)
        #expect(hunk.lines.map(\.noNewlineAtEnd) == [true, true])
        #expect(hunk.lines.map(\.text) == ["old", "new"])
    }

    @Test func blankLineInsideAHunkIsContextButTheTrailingNewlineIsNot() throws {
        let patch = "@@ -1,3 +1,3 @@\n a\n\n-b\n+c\n"
        let hunk = try #require(PatchParser.parse(patch).first)
        #expect(hunk.lines.map(\.kind) == [.context, .context, .deletion, .addition])
        #expect(hunk.lines[1].text.isEmpty)
        #expect(hunk.lines[1].newLine == 2)
    }

    @Test func skipsGitHeadersAndStripsCarriageReturns() throws {
        let patch = """
        diff --git a/a.txt b/a.txt
        index 83db48f..bf269f4 100644
        --- a/a.txt
        +++ b/a.txt
        @@ -1,2 +1,2 @@\r
        -windows\r
        +line endings\r
         kept\r
        """
        let hunk = try #require(PatchParser.parse(patch).first)
        #expect(hunk.header == "@@ -1,2 +1,2 @@")
        #expect(hunk.lines.map(\.text) == ["windows", "line endings", "kept"])
    }

    @Test func linesThatLookLikeHeadersAreContentWhenPrefixed() throws {
        let patch = "@@ -1,2 +1,2 @@\n-@@ not a header\n+--- not a file header\n +++ context"
        let hunk = try #require(PatchParser.parse(patch).first)
        #expect(hunk.lines.map(\.kind) == [.deletion, .addition, .context])
        #expect(hunk.lines.map(\.text) == ["@@ not a header", "--- not a file header", "+++ context"])
    }

    @Test func keepsMultibyteTextIntact() throws {
        let patch = "@@ -1,2 +1,2 @@\n-Grüße 👋\n+\u{301}accent\n \u{FEFF}text"
        let hunk = try #require(PatchParser.parse(patch).first)
        #expect(hunk.lines.map(\.text) == ["Grüße 👋", "\u{301}accent", "\u{FEFF}text"])
    }

    @Test func malformedHeaderSkipsItsLines() {
        #expect(PatchParser.parse("@@ -x +1 @@\n+a").isEmpty)
        #expect(PatchParser.parse("+just a line\n-without a hunk").isEmpty)
        #expect(PatchParser.parse("").isEmpty)
    }
}

struct FilePatchContentTests {
    private func file(
        status: String,
        additions: Int = 0,
        deletions: Int = 0,
        patch: String? = nil,
        previous: String? = nil
    ) -> PullRequestFile {
        PullRequestFile(
            filename: "b.swift",
            status: status,
            additions: additions,
            deletions: deletions,
            patch: patch,
            previousFilename: previous
        )
    }

    @Test func renameWithChangesHasHunks() {
        let content = PatchParser.content(for: file(
            status: "renamed",
            additions: 1,
            deletions: 1,
            patch: "@@ -1 +1 @@\n-a\n+b",
            previous: "a.swift"
        ))
        #expect(content.hunks.count == 1)
        #expect(content.notice == nil)
    }

    @Test func renameWithoutChangesHasNoPatch() {
        let content = PatchParser.content(for: file(status: "renamed", previous: "a.swift"))
        #expect(content == .renamedWithoutChanges)
        #expect(content.notice == "File renamed without changes.")
        #expect(PatchParser.content(for: file(status: "copied")) == .renamedWithoutChanges)
    }

    @Test func binaryFileHasNoPatchAndNoLineCounts() {
        #expect(PatchParser.content(for: file(status: "added")) == .binaryOrEmpty)
        #expect(PatchParser.content(for: file(status: "modified", patch: "")) == .binaryOrEmpty)
    }

    @Test func missingPatchWithChangedLinesIsTooLarge() {
        let content = PatchParser.content(for: file(status: "modified", additions: 4000, deletions: 10))
        #expect(content == .patchTooLarge)
        #expect(content.hunks.isEmpty)
        #expect(content.notice?.contains("too large") == true)
    }

    @Test func patchWithoutHunksIsUnreadable() {
        #expect(PatchParser
            .content(for: file(status: "modified", additions: 1, patch: "garbage")) == .unreadable)
    }

    @Test func decodesRenamesBinaryAndMissingPatchesFromGitHub() throws {
        let files = try PullRequestFilesDecoder.decode(fixture("pull-files-kinds.json"))
        #expect(files.map(\.status) == ["renamed", "renamed", "added", "modified"])
        #expect(files[0].previousFilename == "Sources/Old/Name.swift")
        #expect(files[0].sha == "b1")
        #expect(files.map { PatchParser.content(for: $0) } == [
            PatchParser.content(for: files[0]),
            .renamedWithoutChanges,
            .binaryOrEmpty,
            .patchTooLarge,
        ])
        #expect(PatchParser.content(for: files[0]).hunks.first?.lines.count == 3)
    }
}

func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}
