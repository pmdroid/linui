import Foundation

/// The All/Unread switch above the notification list.
public enum InboxFilter: String, Equatable, Hashable, Sendable, CaseIterable {
    case all
    case unread

    public var title: String {
        switch self {
        case .all: "All"
        case .unread: "Unread"
        }
    }

    public func apply(to items: [InboxItem]) -> [InboxItem] {
        switch self {
        case .all: items
        case .unread: items.filter(\.isUnread)
        }
    }
}

/// Remembers the All/Unread choice for each sidebar bucket. A bucket starts on All.
public struct InboxFilters: Equatable, Sendable {
    private var values: [InboxBucketID: InboxFilter]

    public init(_ values: [InboxBucketID: InboxFilter] = [:]) {
        self.values = values
    }

    public subscript(bucket: InboxBucketID) -> InboxFilter {
        get { values[bucket] ?? .all }
        set { values[bucket] = newValue == .all ? nil : newValue }
    }
}

/// Selection rules for the notification list.
public enum InboxSelection {
    /// The row to select after the visible list changes.
    ///
    /// Keeps the current row while it is visible. When a filter hides it, picks
    /// the next visible row that followed it in `previous`, then the one before
    /// it, so the reader stays in place. Falls back to the first visible row.
    public static func reconcile(
        _ selection: InboxItem.ID?,
        visible: [InboxItem],
        previous: [InboxItem]
    ) -> InboxItem.ID? {
        let visibleIDs = Set(visible.map(\.id))
        guard let selection else {
            return visible.first?.id
        }
        if visibleIDs.contains(selection) {
            return selection
        }
        guard let position = previous.firstIndex(where: { $0.id == selection }) else {
            return visible.first?.id
        }
        let after = previous[(position + 1)...].first { visibleIDs.contains($0.id) }
        let before = previous[..<position].last { visibleIDs.contains($0.id) }
        return (after ?? before ?? visible.first)?.id
    }
}
