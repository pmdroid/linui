import Foundation

/// A parsed Markdown message, such as a Linear comment or project update body.
///
/// The parser covers what Linear's editor writes: paragraphs, headings, bullet,
/// ordered and task lists, fenced code, quotes, rules, and inline code, links,
/// emphasis and mentions. It is pure Foundation so it runs and tests on any host.
public struct MarkdownDocument: Equatable, Sendable {
    public var blocks: [MarkdownBlock]

    public init(blocks: [MarkdownBlock]) {
        self.blocks = blocks
    }

    public init(parsing source: String) {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        blocks = MarkdownBlockParser.parse(lines)
    }

    /// The whole message flattened to one line of plain text, for list rows.
    public var plainText: String {
        let text = blocks.map(\.plainText).joined(separator: " ")
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

public indirect enum MarkdownBlock: Equatable, Sendable {
    case paragraph([MarkdownRun])
    case heading(level: Int, [MarkdownRun])
    case list(MarkdownList)
    case code(language: String?, text: String)
    case quote([MarkdownBlock])
    case rule

    public var plainText: String {
        switch self {
        case let .paragraph(runs), let .heading(_, runs):
            runs.map(\.text).joined()
        case let .list(list):
            list.items.map { item in item.blocks.map(\.plainText).joined(separator: " ") }
                .joined(separator: " ")
        case let .code(_, text):
            text
        case let .quote(blocks):
            blocks.map(\.plainText).joined(separator: " ")
        case .rule:
            ""
        }
    }
}

public struct MarkdownList: Equatable, Sendable {
    public var ordered: Bool
    public var start: Int
    public var items: [MarkdownListItem]

    public init(ordered: Bool, start: Int, items: [MarkdownListItem]) {
        self.ordered = ordered
        self.start = start
        self.items = items
    }
}

public struct MarkdownListItem: Equatable, Sendable {
    /// Nil for a plain item, true or false for a task list checkbox.
    public var checked: Bool?
    public var blocks: [MarkdownBlock]

    public init(checked: Bool? = nil, blocks: [MarkdownBlock]) {
        self.checked = checked
        self.blocks = blocks
    }
}

/// A span of inline text with one set of attributes.
public struct MarkdownRun: Equatable, Sendable {
    public var text: String
    public var styles: MarkdownStyle
    public var link: URL?
    /// True for an `@user` mention or a link to a Linear profile.
    public var isMention: Bool

    public init(_ text: String, styles: MarkdownStyle = [], link: URL? = nil, isMention: Bool = false) {
        self.text = text
        self.styles = styles
        self.link = link
        self.isMention = isMention
    }
}

public struct MarkdownStyle: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let strong = MarkdownStyle(rawValue: 1 << 0)
    public static let emphasis = MarkdownStyle(rawValue: 1 << 1)
    public static let strikethrough = MarkdownStyle(rawValue: 1 << 2)
    public static let code = MarkdownStyle(rawValue: 1 << 3)
}

// MARK: - Blocks

enum MarkdownBlockParser {
    static func parse(_ lines: [String]) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var index = 0

        func flushParagraph() {
            guard !paragraph.isEmpty else {
                return
            }
            let text = paragraph.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
            blocks.append(.paragraph(MarkdownInlineParser.parse(text)))
            paragraph = []
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }
            if let fence = Fence(line: line) {
                flushParagraph()
                let (block, next) = parseFence(fence, lines: lines, from: index + 1)
                blocks.append(block)
                index = next
                continue
            }
            if let heading = heading(trimmed), indent(of: line) < 4 {
                flushParagraph()
                blocks.append(heading)
                index += 1
                continue
            }
            if isRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
                index += 1
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let (block, next) = parseQuote(lines: lines, from: index)
                blocks.append(block)
                index = next
                continue
            }
            if let marker = ListMarker(line: line),
               paragraph.isEmpty || !marker.ordered || marker.number == 1
            {
                flushParagraph()
                let (block, next) = parseList(marker: marker, lines: lines, from: index)
                blocks.append(block)
                index = next
                continue
            }
            paragraph.append(line)
            index += 1
        }
        flushParagraph()
        return blocks
    }

    private struct Fence {
        var character: Character
        var length: Int
        var language: String?

        init?(line: String) {
            let trimmed = line.drop { $0 == " " }
            guard line.count - trimmed.count < 4, let first = trimmed.first,
                  first == "`" || first == "~"
            else {
                return nil
            }
            let run = trimmed.prefix { $0 == first }
            guard run.count >= 3 else {
                return nil
            }
            let info = trimmed.dropFirst(run.count).trimmingCharacters(in: .whitespaces)
            if first == "`", info.contains("`") {
                return nil
            }
            character = first
            length = run.count
            language = info.split(separator: " ").first.map(String.init)
        }

        func closes(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.count >= length && trimmed.allSatisfy { $0 == character }
        }
    }

    private static func parseFence(_ fence: Fence, lines: [String], from start: Int) -> (MarkdownBlock, Int) {
        var body: [String] = []
        var index = start
        while index < lines.count {
            if fence.closes(lines[index]) {
                index += 1
                break
            }
            body.append(lines[index])
            index += 1
        }
        return (.code(language: fence.language, text: body.joined(separator: "\n")), index)
    }

    private static func heading(_ trimmed: String) -> MarkdownBlock? {
        let hashes = trimmed.prefix { $0 == "#" }
        guard (1 ... 6).contains(hashes.count) else {
            return nil
        }
        let rest = trimmed.dropFirst(hashes.count)
        guard rest.isEmpty || rest.first == " " else {
            return nil
        }
        var text = rest.trimmingCharacters(in: .whitespaces)
        let closing = text.reversed().prefix { $0 == "#" }
        if !closing.isEmpty, closing.count == text.count || text.dropLast(closing.count).last == " " {
            text = String(text.dropLast(closing.count)).trimmingCharacters(in: .whitespaces)
        }
        return .heading(level: hashes.count, MarkdownInlineParser.parse(text))
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else {
            return false
        }
        return compact.allSatisfy { $0 == first }
    }

    private static func parseQuote(lines: [String], from start: Int) -> (MarkdownBlock, Int) {
        var inner: [String] = []
        var index = start
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(">") else {
                break
            }
            var content = trimmed.dropFirst()
            if content.first == " " {
                content = content.dropFirst()
            }
            inner.append(String(content))
            index += 1
        }
        return (.quote(parse(inner)), index)
    }

    struct ListMarker {
        var indent: Int
        var ordered: Bool
        var number: Int
        /// Column where the item's text starts.
        var contentColumn: Int
        var content: String

        init?(line: String) {
            let leading = line.prefix { $0 == " " }
            let rest = line.dropFirst(leading.count)
            guard let first = rest.first else {
                return nil
            }
            let markerLength: Int
            if "-*+".contains(first) {
                ordered = false
                number = 1
                markerLength = 1
            } else {
                let digits = rest.prefix { $0.isASCII && $0.isNumber }
                guard (1 ... 9).contains(digits.count), let value = Int(digits) else {
                    return nil
                }
                let delimiter = rest.dropFirst(digits.count).first
                guard delimiter == "." || delimiter == ")" else {
                    return nil
                }
                ordered = true
                number = value
                markerLength = digits.count + 1
            }
            let afterMarker = rest.dropFirst(markerLength)
            guard afterMarker.isEmpty || afterMarker.first == " " else {
                return nil
            }
            let spaces = afterMarker.prefix { $0 == " " }.count
            indent = leading.count
            contentColumn = leading.count + markerLength + max(1, min(spaces, 4))
            content = String(afterMarker.dropFirst(spaces))
        }
    }

    private static func parseList(
        marker first: ListMarker,
        lines: [String],
        from start: Int
    ) -> (MarkdownBlock, Int) {
        var items: [MarkdownListItem] = []
        var current: [String] = [first.content]
        var marker = first
        var index = start + 1

        func finishItem() {
            var content = current
            var checked: Bool?
            if let head = content.first, let task = taskState(head) {
                checked = task.checked
                content[0] = task.rest
            }
            items.append(MarkdownListItem(checked: checked, blocks: parse(content)))
        }

        while index < lines.count {
            let line = lines[index]
            let lineIndent = indent(of: line)
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                let next = lines[(index + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                guard let next, indent(of: next) > first.indent || sibling(next, of: first) != nil else {
                    break
                }
                current.append("")
                index += 1
                continue
            }
            if lineIndent <= first.indent, let next = sibling(line, of: first) {
                finishItem()
                marker = next
                current = [next.content]
                index += 1
                continue
            }
            if lineIndent > first.indent {
                current.append(dropIndent(line, columns: min(lineIndent, marker.contentColumn)))
                index += 1
                continue
            }
            // Lazy continuation of the item's paragraph.
            let startsBlock = ListMarker(line: line) != nil || Fence(line: line) != nil
                || line.trimmingCharacters(in: .whitespaces).hasPrefix(">")
                || line.trimmingCharacters(in: .whitespaces).hasPrefix("#")
            guard !startsBlock, current.last?.isEmpty == false else {
                break
            }
            current.append(line.trimmingCharacters(in: .whitespaces))
            index += 1
        }
        finishItem()
        let list = MarkdownList(ordered: first.ordered, start: first.number, items: items)
        return (.list(list), index)
    }

    private static func sibling(_ line: String, of first: ListMarker) -> ListMarker? {
        guard let marker = ListMarker(line: line), marker.ordered == first.ordered,
              marker.indent <= first.indent
        else {
            return nil
        }
        return marker
    }

    private static func taskState(_ text: String) -> (checked: Bool, rest: String)? {
        let lowered = text.lowercased()
        for (prefix, checked) in [("[ ] ", false), ("[x] ", true)] where lowered.hasPrefix(prefix) {
            return (checked, String(text.dropFirst(prefix.count)))
        }
        if lowered == "[ ]" || lowered == "[x]" {
            return (lowered == "[x]", "")
        }
        return nil
    }

    /// Removes up to `columns` columns of leading spaces and tabs.
    static func dropIndent(_ line: String, columns: Int) -> String {
        var remaining = columns
        var rest = Substring(line)
        while remaining > 0, let first = rest.first, first == " " || first == "\t" {
            remaining -= first == "\t" ? 4 : 1
            rest = rest.dropFirst()
        }
        return String(rest)
    }

    static func indent(of line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " {
                count += 1
            } else if character == "\t" {
                count += 4
            } else {
                break
            }
        }
        return count
    }
}
