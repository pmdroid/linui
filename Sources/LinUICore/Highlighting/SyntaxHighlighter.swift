import Foundation

/// Splits source lines into colored runs for one language. Lexing is
/// line-at-a-time: the returned state carries open block comments,
/// multi-line strings, fences, and block scalars into the next line.
public struct SyntaxHighlighter: Sendable {
    public let language: SyntaxLanguage
    private let engine: Engine

    /// Longer lines (minified bundles, generated JSON) are left plain so one
    /// line cannot stall a whole file.
    public static let maxHighlightedLineBytes = 2000

    private enum Engine: Sendable {
        case code(CodeLexer)
        case markdown(MarkdownLexer)
        case yaml(YAMLLexer)
        case plain
    }

    public init(language: SyntaxLanguage) {
        self.language = language
        if let grammar = CodeGrammar.grammar(for: language) {
            engine = .code(CodeLexer(grammar: grammar))
        } else if language == .markdown {
            engine = .markdown(MarkdownLexer())
        } else if language == .yaml {
            engine = .yaml(YAMLLexer())
        } else {
            engine = .plain
        }
    }

    public init(path: String) {
        self.init(language: SyntaxLanguage.detect(path: path))
    }

    public func lex(_ text: String, state: LexerState = .normal) -> LexedLine {
        guard text.utf8.count <= Self.maxHighlightedLineBytes else {
            return LexedLine(line: .plain(text), state: state)
        }
        switch engine {
        case let .code(lexer):
            return lexer.lex(text, state: state)
        case let .markdown(lexer):
            return lexer.lex(text, state: state)
        case let .yaml(lexer):
            return lexer.lex(text, state: state)
        case .plain:
            return LexedLine(line: .plain(text), state: .normal)
        }
    }

    /// Highlights consecutive lines of one file.
    public func highlight(lines: [String]) -> [HighlightedLine] {
        var state = LexerState.normal
        return lines.map { text in
            let lexed = lex(text, state: state)
            state = lexed.state
            return lexed.line
        }
    }
}
