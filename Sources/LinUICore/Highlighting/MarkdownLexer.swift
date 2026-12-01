import Foundation

/// Line lexer for Markdown: headings, fences, quotes, list markers, code
/// spans, links, emphasis, and HTML comments.
struct MarkdownLexer: Sendable {
    func lex(_ text: String, state: LexerState) -> LexedLine {
        let bytes = Array(text.utf8)
        var tokens = TokenCollector(bytes: bytes)
        let indent = ASCII.leadingSpaces(in: bytes)
        let blockStart = indent < 4

        if case let .fencedCode(fence) = state {
            tokens.add(.code, from: 0, to: bytes.count)
            let closes = blockStart && ASCII.matches(Array(fence.utf8), in: bytes, at: indent)
            return LexedLine(line: tokens.line(), state: closes ? .normal : state)
        }
        if blockStart, let fence = Self.fence(in: bytes, at: indent) {
            tokens.add(.code, from: 0, to: bytes.count)
            return LexedLine(line: tokens.line(), state: .fencedCode(fence: fence))
        }
        if let kind = Self.wholeLineKind(bytes, indent: indent) {
            tokens.add(kind, from: 0, to: bytes.count)
            return LexedLine(line: tokens.line(), state: .normal)
        }
        tokens.add(.plain, from: 0, to: indent)
        let markerEnd = blockStart ? Self.listMarkerEnd(in: bytes, at: indent) : nil
        if let markerEnd {
            tokens.add(.keyword, from: indent, to: markerEnd)
        }
        var inline = InlineScan(bytes: bytes, tokens: tokens)
        inline.run(from: markerEnd ?? indent)
        return LexedLine(line: inline.tokens.line(), state: .normal)
    }

    /// Three or more backticks or tildes open a fence; the run is the closer.
    private static func fence(in bytes: [UInt8], at start: Int) -> String? {
        guard start < bytes.count, bytes[start] == ASCII.backtick || bytes[start] == ASCII.tilde else {
            return nil
        }
        var end = start
        while end < bytes.count, bytes[end] == bytes[start] {
            end += 1
        }
        guard end - start >= 3 else {
            return nil
        }
        return ASCII.string(bytes[start ..< end])
    }

    private static func wholeLineKind(_ bytes: [UInt8], indent: Int) -> TokenKind? {
        guard indent < 4, indent < bytes.count else {
            return nil
        }
        if isHeading(bytes, at: indent) {
            return .heading
        }
        if isThematicBreak(bytes) {
            return .keyword
        }
        if bytes[indent] == ASCII.greater {
            return .comment
        }
        return nil
    }

    private static func isHeading(_ bytes: [UInt8], at start: Int) -> Bool {
        var end = start
        while end < bytes.count, bytes[end] == ASCII.hash {
            end += 1
        }
        let level = end - start
        return (1 ... 6).contains(level) && (end == bytes.count || ASCII.isSpace(bytes[end]))
    }

    private static func isThematicBreak(_ bytes: [UInt8]) -> Bool {
        let marks = bytes.filter { !ASCII.isSpace($0) }
        guard marks.count >= 3, let first = marks.first,
              first == ASCII.minus || first == ASCII.star || first == ASCII.underscore
        else {
            return false
        }
        return marks.allSatisfy { $0 == first }
    }

    /// `- `, `* `, `+ `, `1. ` and `1) ` list markers. Returns the end of the marker.
    private static func listMarkerEnd(in bytes: [UInt8], at start: Int) -> Int? {
        guard start < bytes.count else {
            return nil
        }
        var end = start
        let first = bytes[start]
        if first == ASCII.minus || first == ASCII.star || first == ASCII.plus {
            end += 1
        } else {
            while end < bytes.count, ASCII.isDigit(bytes[end]), end - start < 9 {
                end += 1
            }
            guard end > start, end < bytes.count,
                  bytes[end] == ASCII.dot || bytes[end] == ASCII.closeParen
            else {
                return nil
            }
            end += 1
        }
        guard end == bytes.count || ASCII.isSpace(bytes[end]) else {
            return nil
        }
        return end
    }
}

private struct InlineScan {
    let bytes: [UInt8]
    var tokens: TokenCollector

    mutating func run(from start: Int) {
        var index = start
        while index < bytes.count {
            if let match = match(at: index) {
                tokens.add(match.kind, from: index, to: match.end)
                index = match.end
            } else {
                tokens.add(.plain, from: index, to: index + 1)
                index += 1
            }
        }
    }

    private struct Match {
        var kind: TokenKind
        var end: Int
    }

    private func match(at index: Int) -> Match? {
        switch bytes[index] {
        case ASCII.backtick:
            codeSpan(at: index).map { Match(kind: .code, end: $0) }
        case ASCII.openBracket, ASCII.bang:
            link(at: index).map { Match(kind: .link, end: $0) }
        case ASCII.star, ASCII.underscore:
            emphasis(at: index).map { Match(kind: .emphasis, end: $0) }
        case ASCII.less:
            htmlComment(at: index).map { Match(kind: .comment, end: $0) }
        default:
            nil
        }
    }

    private func run(of byte: UInt8, at start: Int) -> Int {
        var end = start
        while end < bytes.count, bytes[end] == byte {
            end += 1
        }
        return end - start
    }

    private func find(_ pattern: [UInt8], from start: Int) -> Int? {
        var cursor = start
        while cursor < bytes.count {
            if ASCII.matches(pattern, in: bytes, at: cursor) {
                return cursor
            }
            cursor += 1
        }
        return nil
    }

    private func codeSpan(at start: Int) -> Int? {
        let width = run(of: ASCII.backtick, at: start)
        let closer = [UInt8](repeating: ASCII.backtick, count: width)
        return find(closer, from: start + width).map { $0 + width }
    }

    /// `[text](url)` or `![alt](src)`.
    private func link(at start: Int) -> Int? {
        var open = start
        if bytes[start] == ASCII.bang {
            open += 1
            guard open < bytes.count, bytes[open] == ASCII.openBracket else {
                return nil
            }
        }
        guard let close = find([ASCII.closeBracket], from: open + 1),
              close + 1 < bytes.count, bytes[close + 1] == ASCII.openParen,
              let end = find([ASCII.closeParen], from: close + 2)
        else {
            return nil
        }
        return end + 1
    }

    /// `*a*`, `**a**`, `_a_`. Underscores inside words (snake_case) are text.
    private func emphasis(at start: Int) -> Int? {
        let marker = bytes[start]
        if marker == ASCII.underscore, start > 0, ASCII.isIdentifier(bytes[start - 1]) {
            return nil
        }
        let width = min(run(of: marker, at: start), 3)
        let bodyStart = start + width
        guard bodyStart < bytes.count, !ASCII.isSpace(bytes[bodyStart]) else {
            return nil
        }
        let closer = [UInt8](repeating: marker, count: width)
        var cursor = bodyStart + 1
        while let found = find(closer, from: cursor) {
            if !ASCII.isSpace(bytes[found - 1]) {
                return found + width
            }
            cursor = found + 1
        }
        return nil
    }

    private func htmlComment(at start: Int) -> Int? {
        guard ASCII.matches(Array("<!--".utf8), in: bytes, at: start) else {
            return nil
        }
        return find(Array("-->".utf8), from: start + 4).map { $0 + 3 } ?? bytes.count
    }
}
