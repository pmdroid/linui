import Foundation

public extension PullRequestFileDiff {
    /// Whether a comment on `anchor` can be placed in this file's diff.
    /// GitHub rejects a review whose comments point at lines outside it.
    func contains(_ anchor: PatchAnchor) -> Bool {
        lineIDs[anchor] != nil
    }

    func rowID(for anchor: PatchAnchor, layout: DiffLayout) -> PatchRow.ID? {
        guard let lineID = lineIDs[anchor] else { return nil }
        return rows(for: layout).first { row in
            switch row.content {
            case let .line(line): line.id == lineID
            case let .pair(left, right): left?.id == lineID || right?.id == lineID
            default: false
            }
        }?.id
    }

    /// The file's rows with pending comments, and the open comment editor,
    /// placed under their line, after the line's existing threads.
    ///
    /// In the split view a row holds a base and a head line, so drafts on
    /// either half follow that row. Drafts on lines outside the diff are left
    /// out; `PullRequestReviewComposer.unplacedComments(in:)` lists them.
    func rows(
        for layout: DiffLayout,
        drafts: [DraftReviewComment],
        composing: PatchAnchor? = nil
    ) -> [PatchRow] {
        let base = rows(for: layout)
        var extras: [Int: [PatchRow]] = [:]
        for draft in drafts where draft.path == file.filename {
            if let lineID = lineIDs[draft.anchor] {
                extras[lineID, default: []].append(PatchRow(id: "d\(draft.id)", content: .draft(draft)))
            }
        }
        if let composing, let lineID = lineIDs[composing] {
            extras[lineID, default: []].append(PatchRow(
                id: "c\(composing.side.rawValue)\(composing.line)",
                content: .composer(composing)
            ))
        }
        guard !extras.isEmpty else {
            return base
        }
        var rows: [PatchRow] = []
        rows.reserveCapacity(base.count + extras.values.reduce(0) { $0 + $1.count })
        var pending: [PatchRow] = []
        for row in base {
            if case .thread = row.content {
                rows.append(row)
                continue
            }
            rows += pending
            pending = []
            rows.append(row)
            switch row.content {
            case let .line(line):
                pending = extras[line.id] ?? []
            case let .pair(left, right):
                pending = (left.flatMap { extras[$0.id] } ?? [])
                if right?.id != left?.id {
                    pending += right.flatMap { extras[$0.id] } ?? []
                }
            case .hunk, .thread, .draft, .composer:
                break
            }
        }
        return rows + pending
    }
}

public extension PullRequestDiff {
    /// Pending comments whose line is not in this diff: their file left the
    /// pull request, or new commits changed the lines they were written on.
    func unplacedComments(_ drafts: [DraftReviewComment]) -> [DraftReviewComment] {
        let byPath = Dictionary(files.map { ($0.file.filename, $0) }, uniquingKeysWith: { first, _ in first })
        return drafts.filter { draft in
            byPath[draft.path]?.contains(draft.anchor) != true
        }
    }

    /// Every review thread, wherever the pane shows it.
    var allThreads: [ReviewThread] {
        files.flatMap { file in
            file.fileThreads + file.outdatedThreads + file.unifiedRows.compactMap { row in
                if case let .thread(thread) = row.content {
                    return thread
                }
                return nil
            }
        } + otherThreads
    }
}
