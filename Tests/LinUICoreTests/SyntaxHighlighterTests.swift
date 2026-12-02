import Foundation
@testable import LinUICore
import Testing

/// The text of every token of `kind` on a lexed line.
func texts(_ kind: TokenKind, in line: HighlightedLine) -> [String] {
    line.tokens.filter { $0.kind == kind }.map(\.text)
}

func lexLine(_ text: String, _ language: SyntaxLanguage, state: LexerState = .normal) -> LexedLine {
    SyntaxHighlighter(language: language).lex(text, state: state)
}

struct SyntaxLanguageTests {
    @Test(arguments: [
        ("Sources/App/Main.swift", SyntaxLanguage.swift),
        ("web/src/index.ts", .typeScript),
        ("web/src/App.TSX", .typeScript),
        ("scripts/build.mjs", .javaScript),
        ("web/components/Button.jsx", .javaScript),
        ("cmd/server/main.go", .go),
        ("tools/report.py", .python),
        ("README.md", .markdown),
        ("docs/review.markdown", .markdown),
        ("package.json", .json),
        ("Package.resolved", .json),
        (".github/workflows/ci.yml", .yaml),
        ("config/app.yaml", .yaml),
    ])
    func detectsKnownLanguages(path: String, expected: SyntaxLanguage) {
        #expect(SyntaxLanguage.detect(path: path) == expected)
    }

    @Test(arguments: ["Makefile", "LICENSE", "src/lib.rs", "notes.txt", ".gitignore", "archive.tar.gz", ""])
    func unknownFilesFallBackToPlainText(path: String) {
        #expect(SyntaxLanguage.detect(path: path) == .plainText)
    }

    @Test func plainTextIsOneUncoloredRun() {
        let line = lexLine("let x = \"not code\" // here", .plainText).line
        #expect(line.tokens == [HighlightToken(kind: .plain, text: "let x = \"not code\" // here")])
        #expect(lexLine("", .plainText).line.tokens.isEmpty)
    }

    @Test func tokensAlwaysJoinBackToTheLine() {
        let samples: [(String, SyntaxLanguage)] = [
            ("let café = \"naïve ☕️\" // ünïcode", .swift),
            ("const 名前 = `${a}` /* x */ + 1.5e3;", .typeScript),
            ("    - name: \"build\" # 🚀", .yaml),
            ("## Größe **fett** [link](https://x.y) `c`", .markdown),
            ("def f(x): return f'{x}'  # done", .python),
            ("{\"k\": [1, true, null], \"s\": \"\\\"\"}", .json),
            ("func main() { fmt.Println(`raw`) }", .go),
        ]
        for (text, language) in samples {
            #expect(lexLine(text, language).line.text == text, "\(language): \(text)")
        }
    }

    @Test func overlongLinesStayPlain() {
        let text = String(repeating: "let a = 1; ", count: 400)
        let lexed = lexLine(text, .swift, state: .blockComment(depth: 1))
        #expect(lexed.line.tokens.map(\.kind) == [.plain])
        #expect(lexed.state == .blockComment(depth: 1))
    }
}

struct CodeLexerTests {
    @Test func swiftKeywordsTypesStringsAndComments() {
        let line = lexLine("@MainActor public func load(id: UUID) -> String { \"x\" } // done", .swift).line
        #expect(texts(.attribute, in: line) == ["@MainActor"])
        #expect(texts(.keyword, in: line) == ["public", "func"])
        #expect(texts(.function, in: line) == ["load"])
        #expect(texts(.type, in: line) == ["UUID", "String"])
        #expect(texts(.string, in: line) == ["\"x\""])
        #expect(texts(.comment, in: line) == ["// done"])
    }

    @Test func swiftDirectivesLiteralsAndMembers() {
        let line = lexLine("#if DEBUG let ok = self.default ?? nil", .swift).line
        #expect(texts(.keyword, in: line).contains("#if"))
        #expect(texts(.literal, in: line) == ["self", "nil"])
        // `.default` is a member, not the keyword.
        #expect(!texts(.keyword, in: line).contains("default"))
    }

    @Test func numbersKeepFractionsButNotRanges() {
        let line = lexLine("let r = 0..<10; let f = 3.14; let h = 0xFF", .swift).line
        #expect(texts(.number, in: line) == ["0", "10", "3.14", "0xFF"])
    }

    @Test func stringEscapesDoNotCloseTheString() {
        let line = lexLine(#"let s = "a \" b" + c"#, .swift).line
        #expect(texts(.string, in: line) == [#""a \" b""#])
    }

    @Test func swiftBlockCommentsNestAndSpanLines() {
        let first = lexLine("let a = 1 /* outer /* inner */ still", .swift)
        #expect(first.state == .blockComment(depth: 1))
        #expect(texts(.comment, in: first.line) == ["/* outer /* inner */ still"])
        let second = lexLine("end */ let b = 2", .swift, state: first.state)
        #expect(second.state == .normal)
        #expect(texts(.comment, in: second.line) == ["end */"])
        #expect(texts(.keyword, in: second.line) == ["let"])
    }

    @Test func swiftMultilineStringsCarryOver() {
        let open = lexLine("let body = \"\"\"", .swift)
        #expect(open.state == .string(rule: 0))
        let middle = lexLine("  // not a comment", .swift, state: open.state)
        #expect(middle.line.tokens.map(\.kind) == [.string])
        let close = lexLine("  \"\"\" + x", .swift, state: middle.state)
        #expect(close.state == .normal)
        #expect(texts(.string, in: close.line) == ["  \"\"\""])
    }

    @Test func typeScriptTemplatesKeywordsAndBuiltins() {
        let line = lexLine("export const greet = (name: string): void => `hi ${name}`;", .typeScript).line
        #expect(texts(.keyword, in: line) == ["export", "const", "void"])
        #expect(texts(.type, in: line) == ["string"])
        #expect(texts(.string, in: line) == ["`hi ${name}`"])
        let open = lexLine("const q = `select *", .typeScript)
        #expect(open.state == .string(rule: 0))
    }

    @Test func javaScriptHasNoTypeScriptKeywords() {
        let line = lexLine("const $el = interface + type; obj.$x()", .javaScript).line
        #expect(texts(.keyword, in: line) == ["const"])
        #expect(texts(.function, in: line) == ["$x"])
        #expect(!line.tokens.contains { $0.text == "interface" && $0.kind == .keyword })
    }

    @Test func goRawStringsAndBuiltinTypes() {
        let line = lexLine("func Parse(s string) (int, error) { return 0, nil }", .go).line
        #expect(texts(.keyword, in: line) == ["func", "return"])
        #expect(texts(.type, in: line) == ["string", "int", "error"])
        #expect(texts(.function, in: line) == ["Parse"])
        #expect(texts(.literal, in: line) == ["nil"])
        let raw = lexLine("q := `SELECT \\", .go)
        #expect(raw.state == .string(rule: 0))
        let end = lexLine("FROM t`", .go, state: raw.state)
        #expect(end.state == .normal)
        #expect(texts(.string, in: end.line) == ["FROM t`"])
    }

    @Test func pythonPrefixesDecoratorsAndDocstrings() {
        let line = lexLine("    return f\"{x}\" if x is not None else b'raw'  # why", .python).line
        #expect(texts(.string, in: line) == ["f\"{x}\"", "b'raw'"])
        #expect(texts(.keyword, in: line) == ["return", "if", "is", "not", "else"])
        #expect(texts(.literal, in: line) == ["None"])
        #expect(texts(.comment, in: line) == ["# why"])
        #expect(texts(.attribute, in: lexLine("@dataclass(frozen=True)", .python).line) == ["@dataclass"])
        let doc = lexLine("    '''Docs start", .python)
        #expect(doc.state == .string(rule: 1))
    }

    @Test func jsonKeysValuesAndLiterals() {
        let line = lexLine("  \"name\": \"linui\", \"count\": 42, \"ok\": true, \"none\": null", .json).line
        #expect(texts(.property, in: line) == ["\"name\"", "\"count\"", "\"ok\"", "\"none\""])
        #expect(texts(.string, in: line) == ["\"linui\""])
        #expect(texts(.number, in: line) == ["42"])
        #expect(texts(.literal, in: line) == ["true", "null"])
    }
}
