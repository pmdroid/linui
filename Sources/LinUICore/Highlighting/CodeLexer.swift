import Foundation

/// A line lexer for languages described by a `CodeGrammar`. It is a single
/// pass over the UTF-8 bytes, so cost grows linearly with the line.
struct CodeLexer: Sendable {
    let grammar: CodeGrammar

    func lex(_ text: String, state: LexerState) -> LexedLine {
        var scan = CodeLineScan(grammar: grammar, bytes: Array(text.utf8))
        scan.run(from: state)
        return LexedLine(line: scan.tokens.line(), state: scan.state)
    }
}

private struct CodeLineScan {
    let grammar: CodeGrammar
    let bytes: [UInt8]
    var tokens: TokenCollector
    var index = 0
    var state: LexerState = .normal

    init(grammar: CodeGrammar, bytes: [UInt8]) {
        self.grammar = grammar
        self.bytes = bytes
        tokens = TokenCollector(bytes: bytes)
    }

    mutating func run(from start: LexerState) {
        switch start {
        case let .blockComment(depth) where !grammar.blockOpen.isEmpty:
            scanBlockComment(tokenStart: 0, bodyStart: 0, depth: depth)
        case let .string(rule) where rule < grammar.strings.count:
            scanString(rule: rule, tokenStart: 0, bodyStart: 0)
        default:
            break
        }
        while index < bytes.count {
            step()
        }
    }

    private mutating func step() {
        let byte = bytes[index]
        if ASCII.isSpace(byte) {
            var end = index + 1
            while end < bytes.count, ASCII.isSpace(bytes[end]) {
                end += 1
            }
            emit(.plain, to: end)
        } else if grammar.lineComments.contains(where: { ASCII.matches($0, in: bytes, at: index) }) {
            emit(.comment, to: bytes.count)
        } else if ASCII.matches(grammar.blockOpen, in: bytes, at: index) {
            scanBlockComment(tokenStart: index, bodyStart: index + grammar.blockOpen.count, depth: 1)
        } else if let rule = stringRule(at: index) {
            scanString(rule: rule, tokenStart: index, bodyStart: index + grammar.strings[rule].open.count)
        } else if ASCII.isDigit(byte) {
            scanNumber()
        } else if isIdentifierStart(byte) {
            scanWord()
        } else if let kind = markerKind(byte) {
            var end = index + 1
            while end < bytes.count, isIdentifierByte(bytes[end]) {
                end += 1
            }
            emit(kind, to: end)
        } else {
            emit(.plain, to: index + 1)
        }
    }

    private mutating func emit(_ kind: TokenKind, to end: Int) {
        let clamped = min(end, bytes.count)
        tokens.add(kind, from: index, to: clamped)
        index = clamped
    }

    private func stringRule(at position: Int) -> Int? {
        grammar.strings.firstIndex { ASCII.matches($0.open, in: bytes, at: position) }
    }

    /// `@Attribute` / `@decorator` and Swift's `#if`, followed by an identifier.
    private func markerKind(_ byte: UInt8) -> TokenKind? {
        guard index + 1 < bytes.count, isIdentifierStart(bytes[index + 1]) else {
            return nil
        }
        if grammar.attributes, byte == ASCII.atSign {
            return .attribute
        }
        if grammar.directives, byte == ASCII.hash {
            return .keyword
        }
        return nil
    }

    private func isIdentifierStart(_ byte: UInt8) -> Bool {
        (ASCII.isIdentifier(byte) && !ASCII.isDigit(byte)) ||
            (grammar.dollarIdentifiers && byte == ASCII.dollar)
    }

    private func isIdentifierByte(_ byte: UInt8) -> Bool {
        ASCII.isIdentifier(byte) || (grammar.dollarIdentifiers && byte == ASCII.dollar)
    }

    private mutating func scanBlockComment(tokenStart: Int, bodyStart: Int, depth: Int) {
        var depth = depth
        var position = bodyStart
        index = tokenStart
        while position < bytes.count {
            if grammar.nestedBlockComments, ASCII.matches(grammar.blockOpen, in: bytes, at: position) {
                depth += 1
                position += grammar.blockOpen.count
            } else if ASCII.matches(grammar.blockClose, in: bytes, at: position) {
                depth -= 1
                position += grammar.blockClose.count
                if depth == 0 {
                    emit(.comment, to: position)
                    return
                }
            } else {
                position += 1
            }
        }
        emit(.comment, to: bytes.count)
        state = .blockComment(depth: depth)
    }

    private mutating func scanString(rule ruleIndex: Int, tokenStart: Int, bodyStart: Int) {
        let rule = grammar.strings[ruleIndex]
        var position = bodyStart
        index = tokenStart
        while position < bytes.count {
            if rule.escapes, bytes[position] == ASCII.backslash {
                position += 2
            } else if ASCII.matches(rule.close, in: bytes, at: position) {
                position += rule.close.count
                emit(isKey(after: position) ? .property : .string, to: position)
                return
            } else {
                position += 1
            }
        }
        emit(.string, to: bytes.count)
        if rule.multiline {
            state = .string(rule: ruleIndex)
        }
    }

    private func isKey(after position: Int) -> Bool {
        guard grammar.stringKeys else {
            return false
        }
        var cursor = position
        while cursor < bytes.count, ASCII.isSpace(bytes[cursor]) {
            cursor += 1
        }
        return cursor < bytes.count && bytes[cursor] == ASCII.colon
    }

    private mutating func scanNumber() {
        var end = index + 1
        while end < bytes.count {
            let byte = bytes[end]
            let fraction = byte == ASCII.dot && end + 1 < bytes.count && ASCII.isDigit(bytes[end + 1])
            guard ASCII.isIdentifier(byte) || fraction else {
                break
            }
            end += 1
        }
        emit(.number, to: end)
    }

    private mutating func scanWord() {
        let start = index
        var end = index
        while end < bytes.count, isIdentifierByte(bytes[end]) {
            end += 1
        }
        let word = ASCII.string(bytes[start ..< end])
        if grammar.stringPrefixes.contains(word), let rule = stringRule(at: end) {
            scanString(rule: rule, tokenStart: start, bodyStart: end + grammar.strings[rule].open.count)
            return
        }
        emit(classify(word, start: start, end: end), to: end)
    }

    private func classify(_ word: String, start: Int, end: Int) -> TokenKind {
        let isMember = start > 0 && bytes[start - 1] == ASCII.dot
        if !isMember, grammar.keywords.contains(word) {
            return .keyword
        }
        if grammar.literals.contains(word) {
            return .literal
        }
        if grammar.builtinTypes.contains(word) {
            return .type
        }
        if grammar.capitalizedTypes, ASCII.isUppercase(bytes[start]) {
            return .type
        }
        if end < bytes.count, bytes[end] == ASCII.openParen {
            return .function
        }
        return .plain
    }
}
