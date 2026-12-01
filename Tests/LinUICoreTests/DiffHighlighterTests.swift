import Foundation
@testable import LinUICore
import Testing

struct DiffHighlighterTests {
    @Test func splitsAGitHubPatchIntoKindsWithoutPrefixes() {
        let patch = "@@ -1,3 +1,3 @@ struct A {\n let a = 1\n-let b = 2\n+let b = 3\r\n\n\\ No newline at end of file\n"
        let lines = DiffSourceLine.lines(fromPatch: patch)
        #expect(lines.map(\.kind) == [.hunkHeader, .context, .deletion, .addition, .context, .note])
        #expect(lines.map(\.text) == [
            "@@ -1,3 +1,3 @@ struct A {", "let a = 1", "let b = 2", "let b = 3", "",
            "\\ No newline at end of file",
        ])
    }

    @Test func eachLineGetsOneHighlightedLineWithTheSameText() {
        let lines = DiffSourceLine.lines(fromPatch: "@@ -1 +1 @@\n-let a = 1\n+let a = 2\n done()")
        let highlighted = DiffHighlighter.highlight(lines, language: .swift)
        #expect(highlighted.count == lines.count)
        #expect(highlighted.map(\.text) == lines.map(\.text))
        #expect(highlighted[0].tokens.map(\.kind) == [.plain])
        #expect(texts(.keyword, in: highlighted[2]) == ["let"])
        #expect(texts(.function, in: highlighted[3]) == ["done"])
    }

    @Test func aCommentOpenedOnTheOldSideDoesNotLeakIntoAdditions() {
        let lines: [DiffSourceLine] = [
            .init(kind: .hunkHeader, text: "@@ -1,3 +1,3 @@"),
            .init(kind: .deletion, text: "/* removed comment"),
            .init(kind: .addition, text: "let added = 1"),
            .init(kind: .context, text: "*/ let shared = 2"),
        ]
        let highlighted = DiffHighlighter.highlight(lines, language: .swift)
        #expect(highlighted[1].tokens.map(\.kind) == [.comment])
        #expect(texts(.keyword, in: highlighted[2]) == ["let"])
        // Context is drawn from the new side, where no comment is open.
        #expect(texts(.comment, in: highlighted[3]).isEmpty)
    }

    @Test func multilineStatesFlowThroughContextLines() {
        let lines: [DiffSourceLine] = [
            .init(kind: .context, text: "let sql = \"\"\""),
            .init(kind: .addition, text: "  SELECT 1 -- not code"),
            .init(kind: .context, text: "  \"\"\""),
            .init(kind: .addition, text: "let next = 2"),
        ]
        let highlighted = DiffHighlighter.highlight(lines, language: .swift)
        #expect(highlighted[1].tokens.map(\.kind) == [.string])
        #expect(texts(.keyword, in: highlighted[3]) == ["let"])
    }

    @Test func hunkHeadersResetState() {
        let lines: [DiffSourceLine] = [
            .init(kind: .addition, text: "/* never closed in this hunk"),
            .init(kind: .hunkHeader, text: "@@ -40,2 +40,2 @@"),
            .init(kind: .addition, text: "let fresh = true"),
        ]
        let highlighted = DiffHighlighter.highlight(lines, language: .swift)
        #expect(texts(.literal, in: highlighted[2]) == ["true"])
    }

    @Test func unknownLanguagesStayPlain() {
        let lines = DiffSourceLine.lines(fromPatch: "@@ -1 +1 @@\n-fn main() {}\n+fn main() { let x = 1; }")
        let highlighted = DiffHighlighter.highlight(
            lines,
            language: SyntaxLanguage.detect(path: "src/main.rs")
        )
        #expect(highlighted.allSatisfy { $0.tokens.allSatisfy { $0.kind == .plain } })
        #expect(highlighted.map(\.text) == lines.map(\.text))
    }

    /// A rough guard against accidentally quadratic lexing: a 10,000-line
    /// diff must highlight in well under the time it takes to scroll to it.
    @Test func largeDiffsHighlightQuickly() {
        let lines = largeSwiftDiff(lineCount: 10000)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            _ = DiffHighlighter.highlight(lines, language: .swift)
        }
        #expect(elapsed < .seconds(5))
    }
}

func largeSwiftDiff(lineCount: Int) -> [DiffSourceLine] {
    let sources = [
        "    /// Resolves conflicting edits for \\(item.id) before saving.",
        "    func resolve(_ local: Item, remote: Item) async throws -> Item {",
        "        let merged = try await merger.merge(local, remote, policy: .lastWriteWins)",
        "        guard merged.version > 0x10 else { return local } // keep local",
        "        return merged.with(title: \"Resolved: \\(merged.title)\", count: 42)",
    ]
    let kinds: [DiffLineKind] = [.context, .deletion, .addition, .context]
    return (0 ..< lineCount).map { index in
        if index % 200 == 0 {
            return DiffSourceLine(kind: .hunkHeader, text: "@@ -\(index),200 +\(index),200 @@")
        }
        return DiffSourceLine(kind: kinds[index % kinds.count], text: sources[index % sources.count])
    }
}

struct HighlightCacheTests {
    private let key = HighlightKey(revision: "abc...def", path: "Sources/Sync/Resolver.swift")
    private let lines = DiffSourceLine.lines(fromPatch: "@@ -1 +1 @@\n-let a = 1\n+let a = 2")

    @Test func highlightsOnceAndServesRepeatsFromTheCache() async {
        let cache = HighlightCache()
        let first = await cache.highlight(lines, for: key)
        let second = await cache.highlight(lines, for: key)
        #expect(first == second)
        #expect(first.language == .swift)
        #expect(await cache.passes == 1)
        #expect(await cache.cached(key) == first)
    }

    @Test func concurrentRequestsShareOnePass() async {
        let cache = HighlightCache()
        let big = largeSwiftDiff(lineCount: 4000)
        let key = key
        let results = await withTaskGroup(of: HighlightedDiff.self) { group in
            for _ in 0 ..< 8 {
                group.addTask { await cache.highlight(big, for: key) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results.count == 8)
        #expect(Set(results.map(\.lines.count)) == [4000])
        #expect(await cache.passes == 1)
    }

    @Test func revisionsAndChangedPatchesAreSeparateEntries() async {
        let cache = HighlightCache()
        _ = await cache.highlight(lines, for: key)
        let newer = HighlightKey(revision: "abc...fff", path: key.path)
        _ = await cache.highlight(lines, for: newer)
        let edited = DiffSourceLine.lines(fromPatch: "@@ -1 +1 @@\n-let a = 1\n+var a = 3")
        let recomputed = await cache.highlight(edited, for: key)
        #expect(recomputed.lines.map(\.text) == edited.map(\.text))
        #expect(await cache.passes == 3)
    }

    @Test func evictsTheLeastRecentlyUsedFile() async {
        let cache = HighlightCache(capacity: 2)
        let keys = ["a.swift", "b.swift", "c.swift"].map { HighlightKey(revision: "r1", path: $0) }
        _ = await cache.highlight(lines, for: keys[0])
        _ = await cache.highlight(lines, for: keys[1])
        _ = await cache.cached(keys[0])
        _ = await cache.highlight(lines, for: keys[2])
        #expect(await cache.cached(keys[0]) != nil)
        #expect(await cache.cached(keys[1]) == nil)
        #expect(await cache.cached(keys[2]) != nil)
    }

    @Test func languageComesFromThePathAndUnknownIsPlain() async {
        let cache = HighlightCache()
        let diff = await cache.highlight(lines, for: HighlightKey(revision: "r1", path: "Makefile"))
        #expect(diff.language == .plainText)
        #expect(diff.lines.allSatisfy { $0.tokens.allSatisfy { $0.kind == .plain } })
    }
}

struct HighlightPaletteTests {
    @Test(arguments: HighlightAppearance.allCases)
    func everyTokenColorIsReadableOnEveryRowBackground(appearance: HighlightAppearance) {
        let palette = HighlightPalette.palette(for: appearance)
        let rows: [DiffLineKind] = [.context, .addition, .deletion]
        for kind in TokenKind.allCases {
            for row in rows {
                let ratio = palette.color(for: kind).contrast(with: palette.background(for: row))
                #expect(ratio >= 4.5, "\(appearance) \(kind) on \(row): \(ratio)")
            }
        }
        let header = palette.hunkHeader.contrast(with: palette.hunkHeaderBackground)
        #expect(header >= 4.5, "\(appearance) hunk header: \(header)")
    }

    @Test(arguments: HighlightAppearance.allCases)
    func everyTokenKindHasItsOwnColor(appearance: HighlightAppearance) {
        #expect(HighlightPalette.palette(for: appearance).coloredKinds == Set(TokenKind.allCases))
    }

    @Test func darkAndLightUseOppositeBackgrounds() {
        #expect(HighlightPalette.dark.background.luminance < 0.05)
        #expect(HighlightPalette.light.background.luminance > 0.9)
    }

    @Test func contrastMatchesTheWCAGReference() {
        let black = SyntaxColor(hex: 0x000000)
        let white = SyntaxColor(hex: 0xFFFFFF)
        #expect(abs(black.contrast(with: white) - 21) < 0.001)
        #expect(abs(white.contrast(with: white) - 1) < 0.001)
    }
}
