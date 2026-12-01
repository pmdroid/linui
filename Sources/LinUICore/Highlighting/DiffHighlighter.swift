import Foundation

public enum DiffLineKind: String, Equatable, Hashable, Sendable {
    case context
    case addition
    case deletion
    /// `@@ -a,b +c,d @@ …`
    case hunkHeader
    /// `\ No newline at end of file` and anything else that is not source.
    case note
}

/// One line of a unified diff, with the `+`/`-`/space prefix removed from
/// `text` for source lines. Hunk headers and notes keep their full text.
public struct DiffSourceLine: Equatable, Hashable, Sendable {
    public var kind: DiffLineKind
    public var text: String

    public init(kind: DiffLineKind, text: String) {
        self.kind = kind
        self.text = text
    }

    /// Splits a GitHub `patch` field (hunks only, no file headers) into lines.
    public static func lines(fromPatch patch: String) -> [DiffSourceLine] {
        var raw = patch.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        if raw.last?.isEmpty == true {
            raw.removeLast()
        }
        return raw.map { line in
            switch line.first {
            case "+": DiffSourceLine(kind: .addition, text: String(line.dropFirst()))
            case "-": DiffSourceLine(kind: .deletion, text: String(line.dropFirst()))
            case " ": DiffSourceLine(kind: .context, text: String(line.dropFirst()))
            case "@" where line.hasPrefix("@@"): DiffSourceLine(kind: .hunkHeader, text: String(line))
            case nil: DiffSourceLine(kind: .context, text: "")
            default: DiffSourceLine(kind: .note, text: String(line))
            }
        }
    }
}

/// Highlights diff lines so each side reads as real source. The old side
/// (context + deletions) and the new side (context + additions) are lexed as
/// two separate streams, so a block comment opened on a deleted line does not
/// leak into the added lines next to it. Each hunk starts from a clean state
/// because the lines between hunks are not in the patch.
public enum DiffHighlighter {
    public static func highlight(_ lines: [DiffSourceLine], language: SyntaxLanguage) -> [HighlightedLine] {
        let highlighter = SyntaxHighlighter(language: language)
        guard language != .plainText else {
            return lines.map { .plain($0.text) }
        }
        var oldState = LexerState.normal
        var newState = LexerState.normal
        return lines.map { line in
            switch line.kind {
            case .hunkHeader, .note:
                if line.kind == .hunkHeader {
                    oldState = .normal
                    newState = .normal
                }
                return .plain(line.text)
            case .deletion:
                let lexed = highlighter.lex(line.text, state: oldState)
                oldState = lexed.state
                return lexed.line
            case .addition:
                let lexed = highlighter.lex(line.text, state: newState)
                newState = lexed.state
                return lexed.line
            case .context:
                let lexed = highlighter.lex(line.text, state: newState)
                if oldState == newState {
                    oldState = lexed.state
                } else {
                    oldState = highlighter.lex(line.text, state: oldState).state
                }
                newState = lexed.state
                return lexed.line
            }
        }
    }
}
