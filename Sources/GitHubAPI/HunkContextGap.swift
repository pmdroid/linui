public struct HunkContextGap: Equatable, Sendable {
    public let lines: Range<Int>

    public init?(before hunk: PatchHunk, in hunks: [PatchHunk]) {
        guard let index = hunks.firstIndex(where: { $0.id == hunk.id }) else { return nil }
        let previous = index == 0 ? nil : hunks[index - 1]
        let start = previous.map { max(1, $0.newStart + $0.newCount) } ?? 1
        guard start < hunk.newStart else { return nil }
        lines = start ..< hunk.newStart
    }
}
