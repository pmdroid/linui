import Foundation

/// The rows a list has selected, in the order they were picked.
///
/// The list reports a new set on every click: a click picks one row,
/// ⌘-click adds or drops one, ⇧-click adds a range, ⌘A selects every row.
/// The open row, which the detail pane shows, is the most recently picked
/// row still selected. A ⇧-click range opens the row clicked, the end farthest
/// from the row that was open. ⌘A keeps the open row.
public struct InboxMultiSelection: Equatable, Sendable {
    /// Selected ids, oldest pick first. The last one is the open row.
    public private(set) var picks: [String]

    public init(_ id: String? = nil) {
        picks = id.map { [$0] } ?? []
    }

    /// The open row: the latest pick still selected.
    public var primary: String? {
        picks.last
    }

    public var ids: Set<String> {
        Set(picks)
    }

    /// What the list shows as selected when `open` is the window's open row.
    /// Code elsewhere can open a row directly (a deep link, the next row after
    /// an archive); that row alone is selected then.
    public func ids(open: String?) -> Set<String> {
        primary == open ? ids : Set(open.map { [$0] } ?? [])
    }

    /// Takes the set the list reports. `open` is the window's open row and
    /// `order` the list's rows top to bottom. Returns the new open row.
    @discardableResult
    public mutating func update(to new: Set<String>, open: String?, order: [String]) -> String? {
        if primary != open {
            self = InboxMultiSelection(open)
        }
        let anchor = primary
        picks.removeAll { !new.contains($0) }
        let added = order.filter { new.contains($0) && !picks.contains($0) }
            + new.filter { id in !order.contains(id) && !picks.contains(id) }.sorted()
        guard !added.isEmpty else {
            return primary
        }
        let selectsAll = !order.isEmpty && Set(order).isSubset(of: new)
        if selectsAll, let anchor, new.contains(anchor) {
            // ⌘A: the open row stays open.
            picks.removeAll { $0 == anchor }
            picks += added + [anchor]
            return primary
        }
        picks += Self.byDistance(added, from: anchor, order: order)
        return primary
    }

    /// Selects one row, or nothing.
    public mutating func select(_ id: String?) {
        self = InboxMultiSelection(id)
    }

    /// The selected ids in list order. Ids not in `order` come last.
    public func ordered(in order: [String], open: String?) -> [String] {
        let selected = ids(open: open)
        let listed = order.filter { selected.contains($0) }
        return listed + selected.subtracting(listed).sorted()
    }

    /// Nearest to `anchor` first, so a range opens the row farthest from it:
    /// the row the ⇧-click landed on.
    private static func byDistance(_ added: [String], from anchor: String?, order: [String]) -> [String] {
        guard let anchor, let anchorIndex = order.firstIndex(of: anchor) else {
            return added
        }
        return added.enumerated().sorted { lhs, rhs in
            let left = order.firstIndex(of: lhs.element).map { abs($0 - anchorIndex) } ?? Int.max
            let right = order.firstIndex(of: rhs.element).map { abs($0 - anchorIndex) } ?? Int.max
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }
}

/// "Mark all as read" for one inbox on screen.
public enum InboxMarkAll {
    /// The unread rows the bucket lists with `filter` on. Muted rows are in no
    /// bucket but Muted, so All and the project inboxes never include them.
    public static func targets(
        in outline: InboxOutline,
        bucket: InboxBucketID,
        filter: InboxFilter
    ) -> [InboxItem.ID] {
        let items = outline.bucket(id: bucket)?.items ?? []
        return filter.apply(to: items).filter(\.isUnread).map(\.id)
    }
}

public extension InboxController {
    /// Marks every unread row the bucket lists as read, in one optimistic change.
    @discardableResult
    func markAllRead(in bucket: InboxBucketID, filter: InboxFilter) -> Task<Void, Never>? {
        markRead(ids: InboxMarkAll.targets(in: outline, bucket: bucket, filter: filter))
    }
}
