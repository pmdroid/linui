import Foundation

/// A language the diff pane can highlight. Anything else is `.plainText`.
public enum SyntaxLanguage: String, Equatable, Sendable, CaseIterable {
    case swift
    case typeScript
    case javaScript
    case go
    case python
    case markdown
    case json
    case yaml
    case plainText

    /// Picks a language from a repository path such as `Sources/App/Main.swift`.
    /// Unknown extensions fall back to `.plainText`.
    public static func detect(path: String) -> SyntaxLanguage {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let lowered = name.lowercased()
        if let language = fileNames[lowered] {
            return language
        }
        guard let dot = lowered.lastIndex(of: "."), dot != lowered.startIndex else {
            return .plainText
        }
        let ext = String(lowered[lowered.index(after: dot)...])
        return extensions[ext] ?? .plainText
    }

    private static let extensions: [String: SyntaxLanguage] = [
        "swift": .swift,
        "ts": .typeScript,
        "tsx": .typeScript,
        "mts": .typeScript,
        "cts": .typeScript,
        "js": .javaScript,
        "jsx": .javaScript,
        "mjs": .javaScript,
        "cjs": .javaScript,
        "go": .go,
        "py": .python,
        "pyi": .python,
        "md": .markdown,
        "markdown": .markdown,
        "json": .json,
        "jsonc": .json,
        "yml": .yaml,
        "yaml": .yaml,
    ]

    /// Well-known files whose extension does not say what they contain.
    private static let fileNames: [String: SyntaxLanguage] = [
        "package.resolved": .json,
        ".swiftlint.yml": .yaml,
        ".clang-format": .yaml,
    ]
}
