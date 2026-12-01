import Foundation
@testable import LinUICore
import Testing

struct MarkdownBlockTests {
    @Test func paragraphsSplitOnBlankLinesAndKeepLineBreaks() {
        let document = MarkdownDocument(parsing: "First line\nsecond line\n\nNext paragraph")
        #expect(document.blocks == [
            .paragraph([MarkdownRun("First line\nsecond line")]),
            .paragraph([MarkdownRun("Next paragraph")]),
        ])
    }

    @Test func headingsAndRules() {
        let document = MarkdownDocument(parsing: "## On track ##\n\n---\n#hashtag")
        #expect(document.blocks == [
            .heading(level: 2, [MarkdownRun("On track")]),
            .rule,
            .paragraph([MarkdownRun("#hashtag")]),
        ])
    }

    @Test func fencedCodeKeepsItsTextVerbatim() {
        let source = "Before\n```swift\nlet a = **b**\n\n  indented\n```\nAfter"
        let document = MarkdownDocument(parsing: source)
        #expect(document.blocks == [
            .paragraph([MarkdownRun("Before")]),
            .code(language: "swift", text: "let a = **b**\n\n  indented"),
            .paragraph([MarkdownRun("After")]),
        ])
    }

    @Test func unclosedFenceRunsToTheEnd() {
        let document = MarkdownDocument(parsing: "~~~\nstill code")
        #expect(document.blocks == [.code(language: nil, text: "still code")])
    }

    @Test func bulletAndOrderedLists() {
        let document = MarkdownDocument(parsing: "- one\n- two\n\n3. three\n4. four")
        #expect(document.blocks == [
            .list(MarkdownList(ordered: false, start: 1, items: [
                MarkdownListItem(blocks: [.paragraph([MarkdownRun("one")])]),
                MarkdownListItem(blocks: [.paragraph([MarkdownRun("two")])]),
            ])),
            .list(MarkdownList(ordered: true, start: 3, items: [
                MarkdownListItem(blocks: [.paragraph([MarkdownRun("three")])]),
                MarkdownListItem(blocks: [.paragraph([MarkdownRun("four")])]),
            ])),
        ])
    }

    @Test func nestedListsAndTaskItems() throws {
        let document = MarkdownDocument(parsing: "- [x] done\n  - child\n    - grandchild\n- [ ] todo")
        guard case let .list(list) = try #require(document.blocks.first) else {
            Issue.record("Expected a list")
            return
        }
        #expect(document.blocks.count == 1)
        #expect(list.items.map(\.checked) == [true, false])
        #expect(list.items[1].blocks == [.paragraph([MarkdownRun("todo")])])
        let nested = MarkdownList(ordered: false, start: 1, items: [
            MarkdownListItem(blocks: [
                .paragraph([MarkdownRun("child")]),
                .list(MarkdownList(ordered: false, start: 1, items: [
                    MarkdownListItem(blocks: [.paragraph([MarkdownRun("grandchild")])]),
                ])),
            ]),
        ])
        #expect(list.items[0].blocks == [.paragraph([MarkdownRun("done")]), .list(nested)])
    }

    @Test func orderedItemWithNestedBulletsAndLazyContinuation() throws {
        let document = MarkdownDocument(parsing: "1. first\ncontinues\n   - sub\n2. second")
        guard case let .list(list) = try #require(document.blocks.first) else {
            Issue.record("Expected a list")
            return
        }
        #expect(list.ordered)
        #expect(list.items.count == 2)
        #expect(list.items[0].blocks.first == .paragraph([MarkdownRun("first\ncontinues")]))
        #expect(list.items[0].blocks.count == 2)
    }

    @Test func looseListItemsKeepTheirParagraphs() throws {
        let document = MarkdownDocument(parsing: "- one\n\n  more\n- two\n\nafter")
        guard case let .list(list) = try #require(document.blocks.first) else {
            Issue.record("Expected a list")
            return
        }
        #expect(list.items[0].blocks == [.paragraph([MarkdownRun("one")]), .paragraph([MarkdownRun("more")])])
        #expect(document.blocks.last == .paragraph([MarkdownRun("after")]))
    }

    @Test func blockquotesParseTheirContent() {
        let document = MarkdownDocument(parsing: "> quoted **text**\n> - item\n\nafter")
        #expect(document.blocks == [
            .quote([
                .paragraph([MarkdownRun("quoted "), MarkdownRun("text", styles: .strong)]),
                .list(MarkdownList(ordered: false, start: 1, items: [
                    MarkdownListItem(blocks: [.paragraph([MarkdownRun("item")])]),
                ])),
            ]),
            .paragraph([MarkdownRun("after")]),
        ])
    }

    @Test func windowsLineEndings() {
        #expect(MarkdownDocument(parsing: "a\r\n\r\nb").blocks.count == 2)
    }

    @Test func plainTextFlattensToOneLine() {
        let document =
            MarkdownDocument(parsing: "## Title\n\n- **one**\n- [link](https://x.dev)\n\n```\ncode\n```")
        #expect(document.plainText == "Title one link code")
    }
}

struct MarkdownInlineTests {
    @Test func codeSpans() {
        #expect(MarkdownInlineParser.parse("run `swift test` now") == [
            MarkdownRun("run "),
            MarkdownRun("swift test", styles: .code),
            MarkdownRun(" now"),
        ])
        #expect(MarkdownInlineParser.parse("`` a`b ``") == [MarkdownRun("a`b", styles: .code)])
        #expect(MarkdownInlineParser.parse("lonely ` tick") == [MarkdownRun("lonely ` tick")])
    }

    @Test func codeSpansDoNotParseMarkdown() {
        #expect(MarkdownInlineParser.parse("`**@maya** https://x.dev`") == [
            MarkdownRun("**@maya** https://x.dev", styles: .code),
        ])
    }

    @Test func emphasisStrongAndStrikethrough() {
        #expect(MarkdownInlineParser.parse("a **b** *c* _d_ ~~e~~ ***f***") == [
            MarkdownRun("a "),
            MarkdownRun("b", styles: .strong),
            MarkdownRun(" "),
            MarkdownRun("c", styles: .emphasis),
            MarkdownRun(" "),
            MarkdownRun("d", styles: .emphasis),
            MarkdownRun(" "),
            MarkdownRun("e", styles: .strikethrough),
            MarkdownRun(" "),
            MarkdownRun("f", styles: [.strong, .emphasis]),
        ])
    }

    @Test func intrawordUnderscoresAndLoneStarsStayLiteral() {
        #expect(MarkdownInlineParser.parse("snake_case_name and 2 * 3") == [
            MarkdownRun("snake_case_name and 2 * 3"),
        ])
        #expect(MarkdownInlineParser.parse("**not closed") == [MarkdownRun("**not closed")])
    }

    @Test func links() throws {
        let url = try #require(URL(string: "https://linear.app/docs"))
        #expect(MarkdownInlineParser.parse("see [the **docs**](https://linear.app/docs \"Docs\").") == [
            MarkdownRun("see "),
            MarkdownRun("the ", link: url),
            MarkdownRun("docs", styles: .strong, link: url),
            MarkdownRun("."),
        ])
        #expect(MarkdownInlineParser.parse("[broken](") == [MarkdownRun("[broken](")])
    }

    @Test func imagesBecomeLinksWithTheirAltText() throws {
        let url = try #require(URL(string: "https://uploads.linear.app/a.png"))
        #expect(MarkdownInlineParser.parse("![screenshot](https://uploads.linear.app/a.png)") == [
            MarkdownRun("screenshot", link: url),
        ])
        #expect(MarkdownInlineParser.parse("![](https://uploads.linear.app/a.png)") == [
            MarkdownRun("Image", link: url),
        ])
    }

    @Test func bareAndAngleURLs() throws {
        let url = try #require(URL(string: "https://example.com/a_(b)"))
        #expect(MarkdownInlineParser.parse("go to https://example.com/a_(b).") == [
            MarkdownRun("go to "),
            MarkdownRun("https://example.com/a_(b)", link: url),
            MarkdownRun("."),
        ])
        let wrapped = try #require(URL(string: "https://example.com"))
        #expect(MarkdownInlineParser.parse("(https://example.com)") == [
            MarkdownRun("("),
            MarkdownRun("https://example.com", link: wrapped),
            MarkdownRun(")"),
        ])
        #expect(MarkdownInlineParser.parse("<https://example.com>") == [
            MarkdownRun("https://example.com", link: wrapped),
        ])
        let mail = try #require(URL(string: "mailto:maya@example.com"))
        #expect(MarkdownInlineParser.parse("<maya@example.com>") == [
            MarkdownRun("maya@example.com", link: mail),
        ])
        #expect(MarkdownInlineParser.parse("hhttps://nope") == [MarkdownRun("hhttps://nope")])
    }

    @Test func plainMentions() {
        #expect(MarkdownInlineParser.parse("@Pascal, ping @maya.chen.") == [
            MarkdownRun("@Pascal", isMention: true),
            MarkdownRun(", ping "),
            MarkdownRun("@maya.chen", isMention: true),
            MarkdownRun("."),
        ])
    }

    @Test func emailAddressesAreNotMentions() {
        #expect(MarkdownInlineParser.parse("mail maya@example.com or @ alone") == [
            MarkdownRun("mail maya@example.com or @ alone"),
        ])
    }

    @Test func linearProfileAndIssueLinksGetShortLabels() throws {
        let profile = try #require(URL(string: "https://linear.app/northwind/profiles/maya"))
        let issue = try #require(URL(string: "https://linear.app/northwind/issue/ARC-482/sync-conflicts"))
        #expect(MarkdownInlineParser.parse(
            "https://linear.app/northwind/profiles/maya see https://linear.app/northwind/issue/ARC-482/sync-conflicts"
        ) == [
            MarkdownRun("@maya", link: profile, isMention: true),
            MarkdownRun(" see "),
            MarkdownRun("ARC-482", link: issue),
        ])
        #expect(MarkdownInlineParser.parse("[@Maya Chen](https://linear.app/northwind/profiles/maya)") == [
            MarkdownRun("@Maya Chen", link: profile, isMention: true),
        ])
    }

    @Test func escapesProduceLiteralCharacters() {
        #expect(MarkdownInlineParser.parse(#"\*not em\* \@nobody"#) == [MarkdownRun("*not em* @nobody")])
    }

    @Test func nonLinearURLsKeepTheirFullText() throws {
        let url = try #require(URL(string: "https://github.com/pmdroid/linui/pull/7"))
        #expect(LinearLink.label(for: url) == "https://github.com/pmdroid/linui/pull/7")
        #expect(!LinearLink.isProfile(url))
    }
}
