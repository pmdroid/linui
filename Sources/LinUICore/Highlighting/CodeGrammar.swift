import Foundation

/// A string delimiter pair. Rules are tried in order, so put `"""` before `"`.
struct StringRule: Sendable {
    var open: [UInt8]
    var close: [UInt8]
    /// The string may continue on the next line (`"""`, template literals).
    var multiline: Bool
    /// A backslash escapes the next byte.
    var escapes: Bool

    init(_ open: String, _ close: String? = nil, multiline: Bool = false, escapes: Bool = true) {
        self.open = Array(open.utf8)
        self.close = Array((close ?? open).utf8)
        self.multiline = multiline
        self.escapes = escapes
    }
}

/// The table that drives `CodeLexer` for C-family and scripting languages.
struct CodeGrammar: Sendable {
    var keywords: Set<String> = []
    var literals: Set<String> = []
    var builtinTypes: Set<String> = []
    var lineComments: [[UInt8]] = []
    var blockOpen: [UInt8] = []
    var blockClose: [UInt8] = []
    var nestedBlockComments = false
    var strings: [StringRule] = []
    /// Letters that may prefix a string literal, e.g. Python's `f"…"`.
    var stringPrefixes: Set<String> = []
    /// `@Name` is an attribute or decorator.
    var attributes = false
    /// `#if` and friends are keywords (Swift).
    var directives = false
    /// `$` may start or continue an identifier (JavaScript).
    var dollarIdentifiers = false
    /// Capitalized identifiers are types.
    var capitalizedTypes = true
    /// A string directly followed by `:` is a key (JSON).
    var stringKeys = false
}

extension CodeGrammar {
    static func grammar(for language: SyntaxLanguage) -> CodeGrammar? {
        switch language {
        case .swift: swift
        case .typeScript: typeScript
        case .javaScript: javaScript
        case .go: go
        case .python: python
        case .json: json
        case .markdown, .yaml, .plainText: nil
        }
    }

    private static let slashComment = [Array("//".utf8)]
    private static let blockStart = Array("/*".utf8)
    private static let blockEnd = Array("*/".utf8)

    static let swift = CodeGrammar(
        keywords: words("""
        actor any as associatedtype async await break case catch class consuming continue convenience \
        default defer deinit didSet do dynamic else enum extension fallthrough fileprivate final for \
        func get guard if import in indirect infix init inout internal is isolated lazy let macro \
        mutating nonisolated nonmutating open operator optional override package postfix precedencegroup \
        prefix private protocol public repeat required rethrows return set some static struct subscript \
        super switch throw throws try typealias unowned var weak where while willSet borrowing sending
        """),
        literals: words("true false nil self Self"),
        lineComments: slashComment,
        blockOpen: blockStart,
        blockClose: blockEnd,
        nestedBlockComments: true,
        strings: [StringRule("\"\"\"", multiline: true), StringRule("\"")],
        attributes: true,
        directives: true
    )

    private static let scriptKeywords = """
    async await break case catch class const continue debugger default delete do else export extends \
    finally for from function get if import in instanceof let new of return set static super switch \
    throw try typeof var void while with yield
    """

    static let javaScript = CodeGrammar(
        keywords: words(scriptKeywords),
        literals: words("true false null undefined this NaN Infinity"),
        lineComments: slashComment,
        blockOpen: blockStart,
        blockClose: blockEnd,
        strings: [StringRule("`", multiline: true), StringRule("\""), StringRule("'")],
        attributes: true,
        dollarIdentifiers: true
    )

    static let typeScript: CodeGrammar = {
        var grammar = javaScript
        grammar.keywords.formUnion(words("""
        abstract as asserts declare enum implements infer interface is keyof module namespace never \
        override private protected public readonly satisfies type unique
        """))
        grammar.builtinTypes = words("any boolean number object string symbol bigint unknown")
        return grammar
    }()

    static let go = CodeGrammar(
        keywords: words("""
        break case chan const continue default defer else fallthrough for func go goto if import \
        interface map package range return select struct switch type var
        """),
        literals: words("true false nil iota"),
        builtinTypes: words("""
        any bool byte comparable complex64 complex128 error float32 float64 int int8 int16 int32 int64 \
        rune string uint uint8 uint16 uint32 uint64 uintptr
        """),
        lineComments: slashComment,
        blockOpen: blockStart,
        blockClose: blockEnd,
        strings: [StringRule("`", multiline: true, escapes: false), StringRule("\""), StringRule("'")],
        capitalizedTypes: false
    )

    static let python = CodeGrammar(
        keywords: words("""
        and as assert async await break class continue def del elif else except finally for from global \
        if import in is lambda match nonlocal not or pass raise return try while with yield case
        """),
        literals: words("True False None self cls"),
        builtinTypes: words("int float str bytes bool list dict set tuple object type"),
        lineComments: [Array("#".utf8)],
        strings: [
            StringRule("\"\"\"", multiline: true),
            StringRule("'''", multiline: true),
            StringRule("\""),
            StringRule("'"),
        ],
        stringPrefixes: words("r u b f rb br fr rf R U B F RB BR FR RF Rb bR Fr fR"),
        attributes: true
    )

    /// JSON, tolerating the `//` and `/* */` comments of JSONC files.
    static let json = CodeGrammar(
        literals: words("true false null"),
        lineComments: slashComment,
        blockOpen: blockStart,
        blockClose: blockEnd,
        strings: [StringRule("\"")],
        capitalizedTypes: false,
        stringKeys: true
    )

    private static func words(_ list: String) -> Set<String> {
        Set(list.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
    }
}
