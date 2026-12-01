import Foundation

/// What changed between the cached inbox and a freshly polled one.
public struct InboxDiff: Equatable, Sendable {
    /// Rows whose ID was not in the cache, newest first.
    public var inserted: [InboxItem]
    /// Rows present in both whose contents changed (read, snoozed, new comment text).
    public var updated: [InboxItem]
    /// IDs that were cached and are gone now (archived, or fell off the first page).
    public var removedIDs: [String]
    /// True when there was no cache to compare with. Every row is in
    /// `inserted`, but none of them is news.
    public var isInitialLoad: Bool

    public init(
        inserted: [InboxItem] = [],
        updated: [InboxItem] = [],
        removedIDs: [String] = [],
        isInitialLoad: Bool = false
    ) {
        self.inserted = inserted
        self.updated = updated
        self.removedIDs = removedIDs
        self.isInitialLoad = isInitialLoad
    }

    public var isEmpty: Bool {
        inserted.isEmpty && updated.isEmpty && removedIDs.isEmpty
    }

    /// Unread rows that arrived since the last poll. These are the ones a
    /// local notification should announce. Empty on the first load so a
    /// launch does not announce the whole inbox.
    public var newUnread: [InboxItem] {
        isInitialLoad ? [] : inserted.filter(\.isUnread)
    }

    /// Compares `current` with `previous`. Pass nil for `previous` when
    /// nothing is cached yet.
    public static func between(previous: [InboxItem]?, current: [InboxItem]) -> InboxDiff {
        let ordered = current.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id < rhs.id
        }
        guard let previous else {
            return InboxDiff(inserted: ordered, isInitialLoad: true)
        }
        let cached = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var inserted: [InboxItem] = []
        var updated: [InboxItem] = []
        for item in ordered {
            if let old = cached[item.id] {
                if old != item {
                    updated.append(item)
                }
            } else {
                inserted.append(item)
            }
        }
        let currentIDs = Set(current.map(\.id))
        let removed = previous.map(\.id).filter { !currentIDs.contains($0) }
        return InboxDiff(inserted: inserted, updated: updated, removedIDs: removed)
    }
}
