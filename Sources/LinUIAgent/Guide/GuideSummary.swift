import Foundation

/// The one line an inbox row shows for a pull request's Guide: the first
/// sentence of the overview on a single line, clipped. Never the sections,
/// risks or hunks.
public enum GuideSummary {
    /// Longest line, in characters, including the ellipsis.
    public static let maxLength = 160

    /// The first sentence of `overview` with line breaks and runs of spaces
    /// folded into single spaces, clipped at a word to `maxLength`. Nil when
    /// the overview is blank.
    public static func oneLine(_ overview: String, maxLength: Int = maxLength) -> String? {
        let words = overview.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else {
            return nil
        }
        return clip(firstSentence(words.joined(separator: " ")), to: max(maxLength, 2))
    }

    /// Up to and including the first `.`, `!` or `?` that ends the text or
    /// is followed by a space, so `1.2` and `.swift` don't end a sentence.
    static func firstSentence(_ text: String) -> String {
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            if ".!?".contains(text[index]), next == text.endIndex || text[next] == " " {
                return String(text[..<next])
            }
            index = next
        }
        return text
    }

    static func clip(_ text: String, to maxLength: Int) -> String {
        guard text.count > maxLength else {
            return text
        }
        var clipped = String(text.prefix(maxLength - 1))
        if let space = clipped.lastIndex(of: " "),
           clipped.distance(from: clipped.startIndex, to: space) > maxLength / 2
        {
            clipped = String(clipped[..<space])
        }
        while let last = clipped.last, last == " " || last == "," || last == ";" || last == ":" {
            clipped.removeLast()
        }
        return clipped + "…"
    }
}

public extension Guide {
    /// The Guide on one line, for inbox rows: `GuideSummary.oneLine(overview)`.
    var oneLineSummary: String? {
        GuideSummary.oneLine(overview)
    }
}
