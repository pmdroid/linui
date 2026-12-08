import Foundation

public enum PatchLineKind: String, Equatable, Hashable, Sendable {
    case context
    case addition
    case deletion
}

/// One line of a unified diff hunk, with its line numbers in the base
/// (`oldLine`) and head (`newLine`) versions of the file.
public struct PatchLine: Equatable, Hashable, Sendable, Identifiable {
    /// Position of the line in the file's patch, counted across hunks.
    public var id: Int
    public var kind: PatchLineKind
    /// The source text without the `+`, `-` or space marker.
    public var text: String
    public var oldLine: Int?
    public var newLine: Int?
    /// Set when the patch says `\ No newline at end of file` after this line.
    public var noNewlineAtEnd: Bool

    public init(
        id: Int,
        kind: PatchLineKind,
        text: String,
        oldLine: Int?,
        newLine: Int?,
        noNewlineAtEnd: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.oldLine = oldLine
        self.newLine = newLine
        self.noNewlineAtEnd = noNewlineAtEnd
    }

    /// The places a review comment can point at on this line. A context line
    /// exists on both sides.
    public var anchors: [PatchAnchor] {
        switch kind {
        case .context:
            [
                oldLine.map { PatchAnchor(side: .left, line: $0) },
                newLine.map { PatchAnchor(side: .right, line: $0) },
            ]
            .compactMap(\.self)
        case .addition:
            newLine.map { [PatchAnchor(side: .right, line: $0)] } ?? []
        case .deletion:
            oldLine.map { [PatchAnchor(side: .left, line: $0)] } ?? []
        }
    }
}

/// The side of the diff a review comment belongs to, as GitHub names it:
/// `LEFT` is the base version, `RIGHT` the head version.
public enum DiffSide: String, Equatable, Hashable, Sendable, Codable {
    case left = "LEFT"
    case right = "RIGHT"
}

/// A line in one version of the file.
public struct PatchAnchor: Equatable, Hashable, Sendable {
    public var side: DiffSide
    public var line: Int

    public init(side: DiffSide, line: Int) {
        self.side = side
        self.line = line
    }
}

/// One `@@ -a,b +c,d @@` section of a patch.
public struct PatchHunk: Equatable, Sendable, Identifiable {
    /// Position of the hunk in the file's patch.
    public var id: Int
    /// The full `@@ … @@` line, including any section heading after it.
    public var header: String
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    public var lines: [PatchLine]

    public init(
        id: Int,
        header: String,
        oldStart: Int,
        oldCount: Int,
        newStart: Int,
        newCount: Int,
        lines: [PatchLine]
    ) {
        self.id = id
        self.header = header
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.lines = lines
    }
}

/// What the diff pane can show for one changed file.
public enum FilePatchContent: Equatable, Sendable {
    /// A text diff.
    case hunks([PatchHunk])
    /// A rename or copy with identical contents.
    case renamedWithoutChanges
    /// GitHub sent no patch and counted no changed lines: a binary file, or
    /// an empty file that was added or removed.
    case binaryOrEmpty
    /// GitHub left the patch out because the diff is too large.
    case patchTooLarge
    /// The patch text had no hunks LinUI could read.
    case unreadable

    public var hunks: [PatchHunk] {
        if case let .hunks(hunks) = self {
            return hunks
        }
        return []
    }

    /// A one-line explanation for files without a text diff.
    public var notice: String? {
        switch self {
        case .hunks:
            nil
        case .renamedWithoutChanges:
            "File renamed without changes."
        case .binaryOrEmpty:
            "Binary or empty file. There is no text diff to show."
        case .patchTooLarge:
            "This diff is too large for GitHub's API. Open the file on GitHub to see it."
        case .unreadable:
            "LinUI couldn't read this patch. Open the file on GitHub to see it."
        }
    }
}

/// Parses the unified diff `patch` that GitHub returns for each file of a
/// pull request.
///
/// Lines before the first hunk header (`diff --git`, `index`, `---`, `+++`)
/// are skipped, so a full `git diff` section parses too. Hunks end at the next
/// `@@ ` line rather than at the counts in the header, so a header with wrong
/// counts still shows every line.
public enum PatchParser {
    /// Classifies a pull request file and parses its patch when it has one.
    public static func content(for file: PullRequestFile) -> FilePatchContent {
        if let patch = file.patch, !patch.isEmpty {
            let hunks = parse(patch)
            return hunks.isEmpty ? .unreadable : .hunks(hunks)
        }
        if file.additions + file.deletions > 0 {
            return .patchTooLarge
        }
        if file.status == "renamed" || file.status == "copied" {
            return .renamedWithoutChanges
        }
        return .binaryOrEmpty
    }

    public static func parse(_ patch: String) -> [PatchHunk] {
        var patch = patch
        var builder = HunkBuilder()
        patch.withUTF8 { bytes in
            var start = bytes.startIndex
            for end in bytes.indices where bytes[end] == UInt8(ascii: "\n") {
                builder.consume(bytes[start ..< end])
                start = end + 1
            }
            if start < bytes.endIndex {
                builder.consume(bytes[start...])
            }
        }
        return builder.finish()
    }

    /// Reads `@@ -12,7 +12,9 @@ heading`. A missing count means 1.
    static func parseHeader(_ line: String) -> (old: LineRange, new: LineRange)? {
        let tokens = line.split(separator: " ", omittingEmptySubsequences: true)
        guard tokens.count >= 4, tokens[0] == "@@", tokens[3].hasPrefix("@@"),
              tokens[1].hasPrefix("-"), tokens[2].hasPrefix("+"),
              let old = LineRange(tokens[1].dropFirst()),
              let new = LineRange(tokens[2].dropFirst())
        else {
            return nil
        }
        return (old, new)
    }
}

struct LineRange: Equatable {
    var start: Int
    var count: Int

    init?(_ token: Substring) {
        let parts = token.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 2, let start = Int(parts[0]), start >= 0 else {
            return nil
        }
        if parts.count == 2 {
            guard let count = Int(parts[1]), count >= 0 else {
                return nil
            }
            self.count = count
        } else {
            count = 1
        }
        self.start = start
    }
}

private struct HunkBuilder {
    private var hunks: [PatchHunk] = []
    private var current: PatchHunk?
    private var oldLine = 0
    private var newLine = 0
    private var lineID = 0

    mutating func consume(_ raw: Slice<UnsafeBufferPointer<UInt8>>) {
        guard let first = raw.first else {
            // A blank line inside a hunk is a context line whose leading
            // space was trimmed. Past the header's line counts it is padding.
            if expectsMoreLines {
                append(.context, text: "")
            }
            return
        }
        if first == UInt8(ascii: "@"), raw.starts(with: "@@ ".utf8) {
            startHunk(Self.text(in: raw))
            return
        }
        guard current != nil else {
            return
        }
        switch first {
        case UInt8(ascii: " "):
            append(.context, text: Self.text(in: raw.dropFirst()))
        case UInt8(ascii: "+"):
            append(.addition, text: Self.text(in: raw.dropFirst()))
        case UInt8(ascii: "-"):
            append(.deletion, text: Self.text(in: raw.dropFirst()))
        case UInt8(ascii: "\\"):
            markNoNewline()
        default:
            break
        }
    }

    mutating func finish() -> [PatchHunk] {
        closeHunk()
        return hunks
    }

    private var expectsMoreLines: Bool {
        guard let current else {
            return false
        }
        return oldLine - current.oldStart < current.oldCount || newLine - current.newStart < current.newCount
    }

    private mutating func startHunk(_ line: String) {
        closeHunk()
        guard let ranges = PatchParser.parseHeader(line) else {
            current = nil
            return
        }
        current = PatchHunk(
            id: hunks.count,
            header: line,
            oldStart: ranges.old.start,
            oldCount: ranges.old.count,
            newStart: ranges.new.start,
            newCount: ranges.new.count,
            lines: []
        )
        oldLine = ranges.old.start
        newLine = ranges.new.start
    }

    private mutating func closeHunk() {
        if let current {
            hunks.append(current)
        }
        current = nil
    }

    private mutating func append(_ kind: PatchLineKind, text: String) {
        var old: Int?
        var new: Int?
        switch kind {
        case .context:
            old = oldLine
            new = newLine
            oldLine += 1
            newLine += 1
        case .addition:
            new = newLine
            newLine += 1
        case .deletion:
            old = oldLine
            oldLine += 1
        }
        current?.lines.append(PatchLine(id: lineID, kind: kind, text: text, oldLine: old, newLine: new))
        lineID += 1
    }

    private mutating func markNoNewline() {
        guard let last = current?.lines.indices.last else {
            return
        }
        current?.lines[last].noNewlineAtEnd = true
    }

    private static func text(in bytes: Slice<UnsafeBufferPointer<UInt8>>) -> String {
        let line = bytes.last == UInt8(ascii: "\r") ? bytes.dropLast() : bytes
        // Foundation's UTF-8 conversion strips a leading BOM from the source line.
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: line, as: UTF8.self)
    }
}
