import Foundation

/// Line lexer for YAML: keys, scalars, comments, anchors and tags, flow
/// collections, and `|` / `>` block scalars that continue on later lines.
struct YAMLLexer: Sendable {
    func lex(_ text: String, state: LexerState) -> LexedLine {
        let bytes = Array(text.utf8)
        let indent = ASCII.leadingSpaces(in: bytes)
        if case let .blockScalar(keyIndent) = state, indent == bytes.count || indent > keyIndent {
            var tokens = TokenCollector(bytes: bytes)
            tokens.add(.string, from: 0, to: bytes.count)
            return LexedLine(line: tokens.line(), state: state)
        }
        var scan = YAMLLineScan(bytes: bytes)
        let next = scan.run(indent: indent)
        return LexedLine(line: scan.tokens.line(), state: next)
    }
}

private struct YAMLLineScan {
    let bytes: [UInt8]
    var tokens: TokenCollector

    init(bytes: [UInt8]) {
        self.bytes = bytes
        tokens = TokenCollector(bytes: bytes)
    }

    static let literals: Set<String> = ["true", "false", "null", "~", "yes", "no", "on", "off"]

    mutating func run(indent: Int) -> LexerState {
        tokens.add(.plain, from: 0, to: indent)
        var position = indent
        if indent == 0, isDocumentMarker() {
            tokens.add(.keyword, from: 0, to: 3)
            position = 3
        }
        var anchor = indent
        while position < bytes.count, bytes[position] == ASCII.minus, isBlank(orEndAt: position + 1) {
            anchor = position
            tokens.add(.keyword, from: position, to: position + 1)
            position = skipSpaces(from: position + 1)
        }
        if let colon = keyEnd(from: position) {
            anchor = position
            tokens.add(.property, from: position, to: colon)
            tokens.add(.plain, from: colon, to: colon + 1)
            position = colon + 1
        }
        return value(from: position, anchor: anchor)
    }

    private func isDocumentMarker() -> Bool {
        let dashes = ASCII.matches(Array("---".utf8), in: bytes, at: 0)
        let dots = ASCII.matches(Array("...".utf8), in: bytes, at: 0)
        return (dashes || dots) && isBlank(orEndAt: 3)
    }

    private func isBlank(orEndAt position: Int) -> Bool {
        position >= bytes.count || ASCII.isSpace(bytes[position])
    }

    private mutating func skipSpaces(from start: Int) -> Int {
        var end = start
        while end < bytes.count, ASCII.isSpace(bytes[end]) {
            end += 1
        }
        tokens.add(.plain, from: start, to: end)
        return end
    }

    /// The `:` after a mapping key, or nil when the line holds no key.
    private func keyEnd(from start: Int) -> Int? {
        guard start < bytes.count else {
            return nil
        }
        var cursor = start
        let first = bytes[start]
        if first == ASCII.quote || first == ASCII.apostrophe {
            cursor = quotedEnd(from: start)
            while cursor < bytes.count, ASCII.isSpace(bytes[cursor]) {
                cursor += 1
            }
            return cursor < bytes.count && bytes[cursor] == ASCII
                .colon && isBlank(orEndAt: cursor + 1) ? cursor : nil
        }
        let indicators: [UInt8] = [ASCII.hash, ASCII.openBracket, ASCII.openBrace, ASCII.pipe, ASCII.greater]
        guard !indicators.contains(first) else {
            return nil
        }
        while cursor < bytes.count {
            if bytes[cursor] == ASCII.colon, isBlank(orEndAt: cursor + 1) {
                return cursor
            }
            if bytes[cursor] == ASCII.hash, cursor > start, ASCII.isSpace(bytes[cursor - 1]) {
                return nil
            }
            cursor += 1
        }
        return nil
    }

    /// End (exclusive) of a quoted scalar starting at `start`, or the line end.
    private func quotedEnd(from start: Int) -> Int {
        let quote = bytes[start]
        var cursor = start + 1
        while cursor < bytes.count {
            if quote == ASCII.quote, bytes[cursor] == ASCII.backslash {
                cursor += 2
                continue
            }
            if bytes[cursor] == quote {
                let doubled = quote == ASCII.apostrophe && cursor + 1 < bytes
                    .count && bytes[cursor + 1] == quote
                if !doubled {
                    return cursor + 1
                }
                cursor += 1
            }
            cursor += 1
        }
        return bytes.count
    }

    private mutating func value(from start: Int, anchor: Int) -> LexerState {
        let position = skipSpaces(from: start)
        guard position < bytes.count else {
            return .normal
        }
        switch bytes[position] {
        case ASCII.hash:
            tokens.add(.comment, from: position, to: bytes.count)
        case ASCII.pipe, ASCII.greater:
            var end = position + 1
            while end < bytes.count, !ASCII.isSpace(bytes[end]) {
                end += 1
            }
            tokens.add(.keyword, from: position, to: end)
            trailing(from: end)
            return .blockScalar(indent: anchor)
        case ASCII.ampersand, ASCII.star, ASCII.bang:
            var end = position + 1
            while end < bytes.count, !ASCII.isSpace(bytes[end]) {
                end += 1
            }
            tokens.add(.attribute, from: position, to: end)
            return value(from: end, anchor: anchor)
        case ASCII.quote, ASCII.apostrophe:
            let end = quotedEnd(from: position)
            tokens.add(.string, from: position, to: end)
            trailing(from: end)
        case ASCII.openBracket, ASCII.openBrace:
            flow(from: position)
        default:
            plainScalar(from: position)
        }
        return .normal
    }

    /// Whatever follows a complete value: spaces, then maybe a comment.
    private mutating func trailing(from start: Int) {
        var cursor = start
        while cursor < bytes.count {
            if bytes[cursor] == ASCII.hash, cursor == start || ASCII.isSpace(bytes[cursor - 1]) {
                tokens.add(.comment, from: cursor, to: bytes.count)
                return
            }
            tokens.add(.plain, from: cursor, to: cursor + 1)
            cursor += 1
        }
    }

    private func commentStart(from start: Int) -> Int {
        var cursor = start
        while cursor < bytes.count {
            if bytes[cursor] == ASCII.hash, cursor > start, ASCII.isSpace(bytes[cursor - 1]) {
                return cursor
            }
            cursor += 1
        }
        return bytes.count
    }

    private mutating func plainScalar(from start: Int) {
        let limit = commentStart(from: start)
        var end = limit
        while end > start, ASCII.isSpace(bytes[end - 1]) {
            end -= 1
        }
        let text = ASCII.string(bytes[start ..< end])
        tokens.add(Self.scalarKind(text), from: start, to: end)
        tokens.add(.plain, from: end, to: limit)
        tokens.add(.comment, from: limit, to: bytes.count)
    }

    static func scalarKind(_ text: String) -> TokenKind {
        if literals.contains(text.lowercased()) {
            return .literal
        }
        if let first = text.utf8.first,
           ASCII.isDigit(first) || first == ASCII.minus || first == ASCII.plus || first == ASCII.dot,
           Double(text.replacingOccurrences(of: "_", with: "")) != nil
        {
            return .number
        }
        return .string
    }

    /// `[a, b]` and `{key: value}` on one line.
    private mutating func flow(from start: Int) {
        let punctuation: Set<UInt8> = [
            ASCII.openBracket, ASCII.closeBracket, ASCII.openBrace, ASCII.closeBrace, ASCII.comma,
            ASCII.colon,
        ]
        var cursor = start
        while cursor < bytes.count {
            let byte = bytes[cursor]
            if byte == ASCII.hash, ASCII.isSpace(bytes[cursor - 1]) {
                tokens.add(.comment, from: cursor, to: bytes.count)
                return
            }
            if byte == ASCII.quote || byte == ASCII.apostrophe {
                let end = quotedEnd(from: cursor)
                tokens.add(.string, from: cursor, to: end)
                cursor = end
            } else if punctuation.contains(byte) || ASCII.isSpace(byte) {
                tokens.add(.plain, from: cursor, to: cursor + 1)
                cursor += 1
            } else {
                var end = cursor
                while end < bytes.count, !punctuation.contains(bytes[end]), !ASCII.isSpace(bytes[end]) {
                    end += 1
                }
                let text = ASCII.string(bytes[cursor ..< end])
                let isKey = end < bytes.count && bytes[end] == ASCII.colon
                tokens.add(isKey ? .property : Self.scalarKind(text), from: cursor, to: end)
                cursor = end
            }
        }
    }
}
