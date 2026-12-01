import Foundation
import LinUICore

/// A file's parsed patch as input for syntax highlighting
/// (`HighlightCache` / `DiffHighlighter`), plus the way back from a
/// highlighted line to the `PatchLine` it colors.
///
/// The highlighter needs every hunk header in place, because it restarts
/// its lexer state at each hunk, and it needs deletions and additions in
/// patch order so it can lex the base and head sides as separate streams.
/// The pane's rows stay as they are, review threads included; each row looks
/// up its colors by `PatchLine.id`.
///
/// It is built per file when the pane needs it, not for every file of the
/// pull request, so files nobody opens cost nothing.
public struct PatchHighlightSource: Equatable, Sendable {
    /// Each hunk's header, then its lines, in patch order.
    public private(set) var lines: [DiffSourceLine]
    /// The position in `lines` of each patch line, indexed by `PatchLine.id`
    /// (`PatchParser` numbers lines 0, 1, 2, … across hunks); -1 for an ID
    /// that isn't in the patch.
    private var indexByLineID: [Int]

    public init(hunks: [PatchHunk]) {
        let lineCount = hunks.reduce(0) { $0 + $1.lines.count }
        let maxID = hunks.lazy.flatMap(\.lines).map(\.id).max() ?? -1
        var lines: [DiffSourceLine] = []
        var indexByLineID = [Int](repeating: -1, count: maxID + 1)
        lines.reserveCapacity(lineCount + hunks.count)
        for hunk in hunks {
            lines.append(DiffSourceLine(kind: .hunkHeader, text: hunk.header))
            for line in hunk.lines {
                if line.id >= 0 {
                    indexByLineID[line.id] = lines.count
                }
                lines.append(DiffSourceLine(kind: DiffLineKind(line.kind), text: line.text))
            }
        }
        self.lines = lines
        self.indexByLineID = indexByLineID
    }

    /// No source lines to color: the file has no readable hunks.
    public var isEmpty: Bool {
        lines.allSatisfy { $0.kind == .hunkHeader }
    }

    /// The position of a patch line in `lines`.
    public func index(of lineID: PatchLine.ID) -> Int? {
        guard indexByLineID.indices.contains(lineID) else {
            return nil
        }
        let index = indexByLineID[lineID]
        return index < 0 ? nil : index
    }

    /// The colored version of one patch line, if `diff` was highlighted from
    /// these lines. A result for other lines (an older revision with a
    /// different line count) is ignored, so the row falls back to plain text.
    public func highlighted(_ lineID: PatchLine.ID, in diff: HighlightedDiff?) -> HighlightedLine? {
        guard let diff, diff.lines.count == lines.count, let index = index(of: lineID) else {
            return nil
        }
        return diff.lines[index]
    }

    /// The colored lines a diff row shows, keyed by `PatchLine.id`: one for a
    /// unified line, up to two for a split pair, none for headers and threads.
    public func highlighted(_ row: PatchRow, in diff: HighlightedDiff?) -> [PatchLine.ID: HighlightedLine] {
        guard diff != nil else {
            return [:]
        }
        var result: [PatchLine.ID: HighlightedLine] = [:]
        for line in row.patchLines {
            result[line.id] = highlighted(line.id, in: diff)
        }
        return result
    }
}

public extension PatchRow {
    /// The patch lines this row shows.
    var patchLines: [PatchLine] {
        switch content {
        case let .line(line): [line]
        case let .pair(left, right): [left, right].compactMap(\.self)
        case .hunk, .thread, .draft, .composer: []
        }
    }
}

public extension DiffLineKind {
    init(_ kind: PatchLineKind) {
        switch kind {
        case .context: self = .context
        case .addition: self = .addition
        case .deletion: self = .deletion
        }
    }
}

public extension PullRequestFileDiff {
    /// This file's patch as syntax highlighter input.
    var highlightSource: PatchHighlightSource {
        PatchHighlightSource(hunks: content.hunks)
    }
}

public extension PullRequestDiff {
    /// Changes whenever any file's patch can change: the base and head
    /// commits (`"\(baseSHA)...\(headSHA)"`). Without SHAs it falls back to
    /// the pull request and its branch names; the highlight cache also
    /// compares the lines themselves, so a stale key can't show wrong colors.
    var highlightRevision: String {
        if let base = metadata.baseSHA, let head = metadata.headSHA {
            return "\(base)...\(head)"
        }
        let pull = "\(ref.owner)/\(ref.repo)#\(ref.number)"
        return "\(pull):\(metadata.baseSHA ?? metadata.baseRef)...\(metadata.headSHA ?? metadata.headRef)"
    }

    /// The highlight cache key for one file of this pull request.
    func highlightKey(for file: PullRequestFileDiff) -> HighlightKey {
        HighlightKey(revision: highlightRevision, path: file.file.filename)
    }
}
