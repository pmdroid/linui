import Foundation
@testable import LinUICore
import Testing

struct MarkdownLexerTests {
    @Test func headingsQuotesAndRules() {
        #expect(lexLine("## Install", .markdown).line.tokens.map(\.kind) == [.heading])
        #expect(lexLine("#hashtag", .markdown).line.tokens.map(\.kind) != [.heading])
        #expect(lexLine("> quoted", .markdown).line.tokens.map(\.kind) == [.comment])
        #expect(lexLine("---", .markdown).line.tokens.map(\.kind) == [.keyword])
    }

    @Test func inlineCodeLinksAndEmphasis() {
        let line = lexLine(
            "Run `swift test` then see [the docs](https://x.dev) for **all** of _it_.",
            .markdown
        ).line
        #expect(texts(.code, in: line) == ["`swift test`"])
        #expect(texts(.link, in: line) == ["[the docs](https://x.dev)"])
        #expect(texts(.emphasis, in: line) == ["**all**", "_it_"])
    }

    @Test func snakeCaseIsNotEmphasis() {
        let line = lexLine("call load_inbox_items now", .markdown).line
        #expect(texts(.emphasis, in: line).isEmpty)
    }

    @Test func listMarkersAreKeywords() {
        #expect(texts(.keyword, in: lexLine("  - item", .markdown).line) == ["-"])
        #expect(texts(.keyword, in: lexLine("12. step", .markdown).line) == ["12."])
        #expect(texts(.keyword, in: lexLine("**bold** start", .markdown).line).isEmpty)
    }

    @Test func fencedCodeSpansLinesUntilTheMatchingFence() {
        let open = lexLine("```swift", .markdown)
        #expect(open.state == .fencedCode(fence: "```"))
        let body = lexLine("# not a heading", .markdown, state: open.state)
        #expect(body.line.tokens.map(\.kind) == [.code])
        #expect(body.state == open.state)
        let tilde = lexLine("~~~", .markdown, state: open.state)
        #expect(tilde.state == open.state)
        let close = lexLine("```", .markdown, state: open.state)
        #expect(close.state == .normal)
    }

    @Test func htmlComments() {
        let line = lexLine("text <!-- hidden --> more", .markdown).line
        #expect(texts(.comment, in: line) == ["<!-- hidden -->"])
    }
}

struct YAMLLexerTests {
    @Test func keysScalarsAndComments() {
        let line = lexLine("  timeout-minutes: 30 # cap", .yaml).line
        #expect(texts(.property, in: line) == ["timeout-minutes"])
        #expect(texts(.number, in: line) == ["30"])
        #expect(texts(.comment, in: line) == ["# cap"])
    }

    @Test func literalsStringsAndURLs() {
        #expect(texts(.literal, in: lexLine("cache: true", .yaml).line) == ["true"])
        #expect(texts(.literal, in: lexLine("value: ~", .yaml).line) == ["~"])
        #expect(texts(.string, in: lexLine("name: 'CI'", .yaml).line) == ["'CI'"])
        let url = lexLine("url: https://example.com/a#b", .yaml).line
        #expect(texts(.property, in: url) == ["url"])
        #expect(texts(.string, in: url) == ["https://example.com/a#b"])
    }

    @Test func listItemsAnchorsAndTags() {
        let item = lexLine("      - uses: actions/checkout@v4", .yaml).line
        #expect(texts(.keyword, in: item) == ["-"])
        #expect(texts(.property, in: item) == ["uses"])
        #expect(texts(.string, in: item) == ["actions/checkout@v4"])
        let anchor = lexLine("base: &defaults !!map", .yaml).line
        #expect(texts(.attribute, in: anchor) == ["&defaults", "!!map"])
        #expect(texts(.keyword, in: lexLine("---", .yaml).line) == ["---"])
    }

    @Test func flowCollections() {
        let line = lexLine("branches: [main, \"release/*\", 3]", .yaml).line
        #expect(texts(.string, in: line) == ["main", "\"release/*\""])
        #expect(texts(.number, in: line) == ["3"])
    }

    @Test func blockScalarsCoverMoreIndentedLines() {
        let open = lexLine("    run: |", .yaml)
        #expect(open.state == .blockScalar(indent: 4))
        let body = lexLine("      echo \"key: value\" # literal", .yaml, state: open.state)
        #expect(body.line.tokens.map(\.kind) == [.string])
        let blank = lexLine("", .yaml, state: body.state)
        #expect(blank.state == open.state)
        let next = lexLine("    env: prod", .yaml, state: blank.state)
        #expect(next.state == .normal)
        #expect(texts(.property, in: next.line) == ["env"])
        let item = lexLine("  - >-", .yaml)
        #expect(item.state == .blockScalar(indent: 2))
    }
}
