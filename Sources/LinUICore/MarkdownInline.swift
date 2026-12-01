import Foundation

/// Inline Markdown: code spans, links, images, autolinks, bare URLs, `@mentions`,
/// strong, emphasis and strikethrough. Unmatched delimiters stay as literal text.
enum MarkdownInlineParser {
    static func parse(_ text: String) -> [MarkdownRun] {
        merge(parse(Array(text), styles: []))
    }

    private typealias Match = (runs: [MarkdownRun], end: Int)

    private static func parse(_ chars: [Character], styles: MarkdownStyle) -> [MarkdownRun] {
        var runs: [MarkdownRun] = []
        var buffer = ""
        var index = 0
        while index < chars.count {
            if let match = firstMatch(chars, at: index, styles: styles) {
                if !buffer.isEmpty {
                    runs.append(MarkdownRun(buffer, styles: styles))
                    buffer = ""
                }
                runs += match.runs
                index = match.end
            } else {
                buffer.append(chars[index])
                index += 1
            }
        }
        if !buffer.isEmpty {
            runs.append(MarkdownRun(buffer, styles: styles))
        }
        return runs
    }

    private static func firstMatch(_ chars: [Character], at index: Int, styles: MarkdownStyle) -> Match? {
        guard triggers.contains(chars[index]) else {
            return nil
        }
        return escape(chars, index, styles)
            ?? codeSpan(chars, index, styles)
            ?? image(chars, index, styles)
            ?? link(chars, index, styles)
            ?? autolink(chars, index, styles)
            ?? emphasis(chars, index, styles)
            ?? bareURL(chars, index, styles)
            ?? mention(chars, index, styles)
    }

    private static let triggers: Set<Character> = ["\\", "`", "!", "[", "<", "*", "_", "~", "h", "@"]
    private static let escapable: Set<Character> = Set("\\`*_{}[]()#+-.!~|<>\"'@")

    // MARK: Matchers

    private static func escape(_ chars: [Character], _ index: Int, _ styles: MarkdownStyle) -> Match? {
        guard chars[index] == "\\", index + 1 < chars.count, escapable.contains(chars[index + 1]) else {
            return nil
        }
        return ([MarkdownRun(String(chars[index + 1]), styles: styles)], index + 2)
    }

    private static func codeSpan(_ chars: [Character], _ index: Int, _ styles: MarkdownStyle) -> Match? {
        guard chars[index] == "`" else {
            return nil
        }
        let length = runLength(chars, at: index)
        guard let close = closingCodeRun(chars, from: index + length, length: length) else {
            // No closing run: the backticks are literal text.
            return ([MarkdownRun(String(repeating: "`", count: length), styles: styles)], index + length)
        }
        var content = String(chars[(index + length) ..< close]).replacingOccurrences(of: "\n", with: " ")
        if content.count >= 2, content.first == " ", content.last == " ",
           content.contains(where: { $0 != " " })
        {
            content = String(content.dropFirst().dropLast())
        }
        return ([MarkdownRun(content, styles: styles.union(.code))], close + length)
    }

    private static func image(_ chars: [Character], _ index: Int, _ styles: MarkdownStyle) -> Match? {
        guard chars[index] == "!", index + 1 < chars.count, chars[index + 1] == "[",
              let parsed = bracketLink(chars, at: index + 1)
        else {
            return nil
        }
        let alt = String(chars[parsed.label]).trimmingCharacters(in: .whitespaces)
        let label = alt.isEmpty ? "Image" : alt
        return ([MarkdownRun(label, styles: styles, link: parsed.url)], parsed.end)
    }

    private static func link(_ chars: [Character], _ index: Int, _ styles: MarkdownStyle) -> Match? {
        guard chars[index] == "[", let parsed = bracketLink(chars, at: index) else {
            return nil
        }
        let labelText = String(chars[parsed.label])
        let isMention = labelText.hasPrefix("@") || parsed.url.map(LinearLink.isProfile) == true
        var runs = parse(Array(chars[parsed.label]), styles: styles)
        if runs.isEmpty, let url = parsed.url {
            runs = [MarkdownRun(LinearLink.label(for: url), styles: styles)]
        }
        for offset in runs.indices {
            runs[offset].link = runs[offset].link ?? parsed.url
            runs[offset].isMention = runs[offset].isMention || isMention
        }
        return (runs, parsed.end)
    }

    private static func autolink(_ chars: [Character], _ index: Int, _ styles: MarkdownStyle) -> Match? {
        guard chars[index] == "<", let close = chars[index...].firstIndex(of: ">") else {
            return nil
        }
        let body = String(chars[(index + 1) ..< close])
        guard !body.contains(where: \.isWhitespace) else {
            return nil
        }
        if body.contains("://"), let url = URL(string: body) {
            return ([linkRun(url, styles: styles)], close + 1)
        }
        if body.contains("@"), !body.hasPrefix("@"), let url = URL(string: "mailto:\(body)") {
            return ([MarkdownRun(body, styles: styles, link: url)], close + 1)
        }
        return nil
    }

    private static func emphasis(_ chars: [Character], _ index: Int, _ styles: MarkdownStyle) -> Match? {
        let delimiter = chars[index]
        guard "*_~".contains(delimiter) else {
            return nil
        }
        if delimiter == "_", index > 0, isWordCharacter(chars[index - 1]) {
            return nil
        }
        let available = runLength(chars, at: index)
        let options: [(length: Int, style: MarkdownStyle)] = delimiter == "~"
            ? [(2, .strikethrough)]
            : [(2, .strong), (1, .emphasis)]
        for option in options where available >= option.length {
            let start = index + option.length
            guard start < chars.count, !chars[start].isWhitespace,
                  let close = closingDelimiter(delimiter, length: option.length, in: chars, from: start)
            else {
                continue
            }
            let inner = Array(chars[start ..< close])
            return (parse(inner, styles: styles.union(option.style)), close + option.length)
        }
        return nil
    }

    private static func bareURL(_ chars: [Character], _ index: Int, _ styles: MarkdownStyle) -> Match? {
        guard chars[index] == "h", index == 0 || urlBoundary.contains(chars[index - 1]) else {
            return nil
        }
        let rest = String(chars[index ..< min(chars.count, index + 8)])
        guard rest.hasPrefix("https://") || rest.hasPrefix("http://") else {
            return nil
        }
        var end = index
        while end < chars.count, !chars[end].isWhitespace, chars[end] != "<" {
            end += 1
        }
        while end > index, trailingURLPunctuation.contains(chars[end - 1]) || unbalancedParen(
            chars,
            index,
            end
        ) {
            end -= 1
        }
        guard let url = URL(string: String(chars[index ..< end])), url.host != nil else {
            return nil
        }
        return ([linkRun(url, styles: styles)], end)
    }

    private static func mention(_ chars: [Character], _ index: Int, _ styles: MarkdownStyle) -> Match? {
        guard chars[index] == "@",
              index == 0 || !(isWordCharacter(chars[index - 1]) || chars[index - 1] == ".")
        else {
            return nil
        }
        var end = index + 1
        while end < chars.count, isWordCharacter(chars[end]) || "._-".contains(chars[end]) {
            end += 1
        }
        while end > index + 1, ".-_".contains(chars[end - 1]) {
            end -= 1
        }
        guard end > index + 1, isWordCharacter(chars[index + 1]) else {
            return nil
        }
        return ([MarkdownRun(String(chars[index ..< end]), styles: styles, isMention: true)], end)
    }

    // MARK: Helpers

    private static let urlBoundary: Set<Character> = [" ", "\n", "\t", "(", "*", "_", "~", "\"", "'", ":"]
    private static let trailingURLPunctuation: Set<Character> = [
        ".",
        ",",
        ":",
        ";",
        "!",
        "?",
        "\"",
        "'",
        "*",
        "_",
        "~",
    ]

    private static func unbalancedParen(_ chars: [Character], _ start: Int, _ end: Int) -> Bool {
        guard chars[end - 1] == ")" else {
            return false
        }
        let slice = chars[start ..< end]
        return slice.count(where: { $0 == ")" }) > slice.count(where: { $0 == "(" })
    }

    private static func linkRun(_ url: URL, styles: MarkdownStyle) -> MarkdownRun {
        MarkdownRun(
            LinearLink.label(for: url),
            styles: styles,
            link: url,
            isMention: LinearLink.isProfile(url)
        )
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    private static func runLength(_ chars: [Character], at index: Int) -> Int {
        var end = index
        while end < chars.count, chars[end] == chars[index] {
            end += 1
        }
        return end - index
    }

    private static func closingCodeRun(_ chars: [Character], from start: Int, length: Int) -> Int? {
        var index = start
        while index < chars.count {
            guard chars[index] == "`" else {
                index += 1
                continue
            }
            let run = runLength(chars, at: index)
            if run == length {
                return index
            }
            index += run
        }
        return nil
    }

    /// Finds the closing delimiter run, skipping code spans. In a longer run such
    /// as `***`, the closer is taken from the run's end so `***a***` nests.
    private static func closingDelimiter(
        _ delimiter: Character,
        length: Int,
        in chars: [Character],
        from start: Int
    ) -> Int? {
        var index = start
        while index < chars.count {
            if chars[index] == "`", let close = closingCodeRun(
                chars,
                from: index + runLength(chars, at: index),
                length: runLength(chars, at: index)
            ) {
                index = close + runLength(chars, at: close)
                continue
            }
            guard chars[index] == delimiter else {
                index += 1
                continue
            }
            let run = runLength(chars, at: index)
            let candidate = index + run - length
            if run >= length, candidate > start, !chars[candidate - 1].isWhitespace {
                let afterClose = candidate + length
                let intraword = delimiter == "_" && afterClose < chars.count
                    && isWordCharacter(chars[afterClose])
                if !intraword {
                    return candidate
                }
            }
            index += run
        }
        return nil
    }

    private struct BracketLink {
        var label: Range<Int>
        var url: URL?
        var end: Int
    }

    /// Parses `[label](destination "title")` starting at the `[`.
    private static func bracketLink(_ chars: [Character], at open: Int) -> BracketLink? {
        guard let close = matching(chars, from: open, open: "[", close: "]"),
              close + 1 < chars.count, chars[close + 1] == "(",
              let end = matching(chars, from: close + 1, open: "(", close: ")")
        else {
            return nil
        }
        var destination = String(chars[(close + 2) ..< end]).trimmingCharacters(in: .whitespacesAndNewlines)
        if destination.hasPrefix("<"), let closing = destination.firstIndex(of: ">") {
            destination = String(destination[destination.index(after: destination.startIndex) ..< closing])
        } else if let space = destination.firstIndex(where: \.isWhitespace) {
            destination = String(destination[..<space])
        }
        let url = URL(string: destination)
            ?? destination.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init)
        return BracketLink(label: (open + 1) ..< close, url: destination.isEmpty ? nil : url, end: end + 1)
    }

    private static func matching(
        _ chars: [Character],
        from start: Int,
        open: Character,
        close: Character
    ) -> Int? {
        var depth = 0
        var index = start
        while index < chars.count {
            let character = chars[index]
            if character == "\\" {
                index += 2
                continue
            }
            if character == open {
                depth += 1
            } else if character == close {
                depth -= 1
                if depth == 0 {
                    return index
                }
            }
            index += 1
        }
        return nil
    }

    private static func merge(_ runs: [MarkdownRun]) -> [MarkdownRun] {
        var merged: [MarkdownRun] = []
        for run in runs where !run.text.isEmpty {
            if var last = merged.last, last.styles == run.styles, last.link == run.link,
               last.isMention == run.isMention
            {
                last.text += run.text
                merged[merged.count - 1] = last
            } else {
                merged.append(run)
            }
        }
        return merged
    }
}

/// Short labels for Linear URLs that appear bare in comments.
public enum LinearLink {
    /// `https://linear.app/acme/issue/ARC-482/slug` reads as `ARC-482`,
    /// `https://linear.app/acme/profiles/maya` reads as `@maya`.
    /// Other URLs keep their full text.
    public static func label(for url: URL) -> String {
        let parts = linearPath(url)
        if parts.count >= 3, parts[1] == "issue" {
            return parts[2]
        }
        if parts.count >= 3, parts[1] == "profiles" {
            return "@\(parts[2])"
        }
        return url.absoluteString
    }

    public static func isProfile(_ url: URL) -> Bool {
        let parts = linearPath(url)
        return parts.count >= 3 && parts[1] == "profiles"
    }

    private static func linearPath(_ url: URL) -> [String] {
        guard let host = url.host?.lowercased(), host == "linear.app" || host.hasSuffix(".linear.app") else {
            return []
        }
        return url.path.split(separator: "/").map(String.init)
    }
}
