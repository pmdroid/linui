import Foundation

public extension PatchRow {
    /// True for the `@@ … @@` row that starts a hunk.
    var isHunkHeader: Bool {
        if case .hunk = content {
            return true
        }
        return false
    }

    /// The rows of hunk `id` in `rows` (one file's rows in either layout,
    /// with or without review drafts placed): its header row and everything
    /// up to the next hunk's header. Threads, drafts and the comment editor
    /// stay under their line, so a hunk shown on its own still takes inline
    /// comments. Empty when the file has no such hunk.
    static func rows(inHunk id: Int, of rows: [PatchRow]) -> ArraySlice<PatchRow> {
        let headerID = "h\(id)"
        guard let start = rows.firstIndex(where: { $0.id == headerID && $0.isHunkHeader }) else {
            return []
        }
        let next = rows.index(after: start)
        let end = rows[next...].firstIndex(where: \.isHunkHeader) ?? rows.endIndex
        return rows[start ..< end]
    }
}
