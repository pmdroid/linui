import Foundation

/// What a run of source text is, independent of how it is colored.
public enum TokenKind: String, Equatable, Hashable, Sendable, CaseIterable {
    case plain
    case keyword
    case type
    case literal
    case string
    case number
    case comment
    case function
    case attribute
    case property
    case heading
    case emphasis
    case link
    case code
}

public struct HighlightToken: Equatable, Hashable, Sendable {
    public var kind: TokenKind
    public var text: String

    public init(kind: TokenKind, text: String) {
        self.kind = kind
        self.text = text
    }
}

/// One source line split into colored runs. Joining the runs gives back the
/// original line.
public struct HighlightedLine: Equatable, Hashable, Sendable {
    public var tokens: [HighlightToken]

    public init(tokens: [HighlightToken]) {
        self.tokens = tokens
    }

    public static func plain(_ text: String) -> HighlightedLine {
        HighlightedLine(tokens: text.isEmpty ? [] : [HighlightToken(kind: .plain, text: text)])
    }

    public var text: String {
        tokens.map(\.text).joined()
    }
}

/// What a lexer carries from one line to the next.
public enum LexerState: Equatable, Hashable, Sendable {
    case normal
    /// Inside a block comment; `depth` counts nested openers (Swift nests them).
    case blockComment(depth: Int)
    /// Inside a string that spans lines, opened by the grammar's string rule
    /// at `rule`.
    case string(rule: Int)
    /// Inside a Markdown fenced code block opened by `fence` (``` or ~~~).
    case fencedCode(fence: String)
    /// Inside a YAML `|` or `>` block scalar whose key sits at `indent`.
    case blockScalar(indent: Int)
}

public struct LexedLine: Equatable, Sendable {
    public var line: HighlightedLine
    public var state: LexerState

    public init(line: HighlightedLine, state: LexerState) {
        self.line = line
        self.state = state
    }
}

/// Collects byte ranges of one UTF-8 line and merges neighbours of the same
/// kind. Lexers only split at ASCII bytes, so every range is valid UTF-8.
struct TokenCollector {
    let bytes: [UInt8]
    private var runs: [Run] = []

    private struct Run {
        var kind: TokenKind
        var start: Int
        var end: Int
    }

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func add(_ kind: TokenKind, from start: Int, to end: Int) {
        guard end > start else {
            return
        }
        if var last = runs.last, last.kind == kind, last.end == start {
            last.end = end
            runs[runs.count - 1] = last
        } else {
            runs.append(Run(kind: kind, start: start, end: end))
        }
    }

    func line() -> HighlightedLine {
        HighlightedLine(tokens: runs.map {
            HighlightToken(kind: $0.kind, text: ASCII.string(bytes[$0.start ..< $0.end]))
        })
    }
}

enum ASCII {
    static let tab: UInt8 = 9
    static let space: UInt8 = 32
    static let quote: UInt8 = 34
    static let hash: UInt8 = 35
    static let dollar: UInt8 = 36
    static let ampersand: UInt8 = 38
    static let apostrophe: UInt8 = 39
    static let openParen: UInt8 = 40
    static let closeParen: UInt8 = 41
    static let star: UInt8 = 42
    static let plus: UInt8 = 43
    static let comma: UInt8 = 44
    static let minus: UInt8 = 45
    static let dot: UInt8 = 46
    static let colon: UInt8 = 58
    static let less: UInt8 = 60
    static let greater: UInt8 = 62
    static let question: UInt8 = 63
    static let atSign: UInt8 = 64
    static let openBracket: UInt8 = 91
    static let backslash: UInt8 = 92
    static let closeBracket: UInt8 = 93
    static let underscore: UInt8 = 95
    static let backtick: UInt8 = 96
    static let openBrace: UInt8 = 123
    static let pipe: UInt8 = 124
    static let closeBrace: UInt8 = 125
    static let tilde: UInt8 = 126
    static let bang: UInt8 = 33

    /// Decodes a slice of a line's UTF-8 bytes. Lexers only cut at ASCII
    /// bytes, which never occur inside a multi-byte sequence, so every slice
    /// is valid UTF-8 and the non-failable decoder loses nothing.
    static func string(_ bytes: ArraySlice<UInt8>) -> String {
        // swiftlint:disable:next optional_data_string_conversion
        String(decoding: bytes, as: UTF8.self)
    }

    static func isDigit(_ byte: UInt8) -> Bool {
        byte >= 48 && byte <= 57
    }

    static func isUppercase(_ byte: UInt8) -> Bool {
        byte >= 65 && byte <= 90
    }

    static func isLetter(_ byte: UInt8) -> Bool {
        isUppercase(byte) || (byte >= 97 && byte <= 122)
    }

    static func isSpace(_ byte: UInt8) -> Bool {
        byte == space || byte == tab || byte == 13
    }

    /// Identifier bytes: ASCII letters, digits, `_`, and any non-ASCII byte so
    /// Unicode identifiers stay in one token.
    static func isIdentifier(_ byte: UInt8) -> Bool {
        isLetter(byte) || isDigit(byte) || byte == underscore || byte >= 0x80
    }

    static func matches(_ pattern: [UInt8], in bytes: [UInt8], at index: Int) -> Bool {
        guard !pattern.isEmpty, index + pattern.count <= bytes.count else {
            return false
        }
        for offset in 0 ..< pattern.count where bytes[index + offset] != pattern[offset] {
            return false
        }
        return true
    }

    static func leadingSpaces(in bytes: [UInt8]) -> Int {
        var count = 0
        while count < bytes.count, isSpace(bytes[count]) {
            count += 1
        }
        return count
    }
}
