import Foundation

/// The filter tabs in the menu bar popover.
public enum MenuBarFilter: String, CaseIterable, Sendable, Identifiable {
    case all
    case mentions
    case reviews

    public var id: Self {
        self
    }

    public var title: String {
        switch self {
        case .all:
            "All"
        case .mentions:
            "Mentions"
        case .reviews:
            "Reviews"
        }
    }

    /// Mentions and Reviews use `AlertCategory`, the same split as the
    /// notification settings: Linear's reason (`mentions`, `reviews`) first,
    /// then the row's kind (`issueMention`, `issueReviewRequested`, …).
    /// Reviews also keeps every pull request row, like the sidebar's Reviews.
    public func matches(_ item: InboxItem) -> Bool {
        switch self {
        case .all:
            true
        case .mentions:
            AlertCategory.classify(item) == .mentions
        case .reviews:
            item.category == .pullRequest || AlertCategory.classify(item) == .reviews
        }
    }

    /// What the popover says when no unread row matches the filter.
    public var caughtUpDetail: String {
        switch self {
        case .all:
            "No unread notifications."
        case .mentions:
            "No unread mentions."
        case .reviews:
            "No unread review requests."
        }
    }
}

/// What the menu bar shows: the newest unread rows for a filter, the unread
/// total for the badge, and the rows "Mark all read" sends to Linear.
///
/// Every function here works on one set: the unread rows of the rows it is
/// given. The popover passes `InboxController.attentionItems`, which already
/// leaves out muted rows, rows of muted or hidden projects, and rows
/// archived or snoozed (including changes
/// still on their way to Linear, or settling against stale polls), so the
/// list, the header count and the badge always count the same rows.
public enum MenuBarFeed {
    /// Rows the popover lists at most.
    public static let defaultLimit = 8

    /// The empty state's title when no unread row matches the filter.
    public static let caughtUpTitle = "All caught up"

    /// The unread rows that match `filter`, in the order given.
    public static func unread(_ items: [InboxItem], filter: MenuBarFilter = .all) -> [InboxItem] {
        items.filter { $0.isUnread && filter.matches($0) }
    }

    /// The newest `limit` unread rows that match `filter`, newest first. Read
    /// rows are left out. Ties keep the sidebar's order (by id).
    public static func latest(
        _ items: [InboxItem],
        filter: MenuBarFilter,
        limit: Int = defaultLimit
    ) -> [InboxItem] {
        let sorted = unread(items, filter: filter).sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id < rhs.id
        }
        return Array(sorted.prefix(max(limit, 0)))
    }

    /// The rows the popover draws. While the pointer is over the list,
    /// `pinned` holds the rows it showed when the pointer came in: they stay
    /// in place, in the same order, so nothing moves under the cursor. Each
    /// takes its current state from `current` (a row read meanwhile loses its
    /// unread dot); a row no longer there (archived) keeps its last state.
    /// Once the pointer leaves (`pinned` is nil) the rows that left `latest`
    /// go, and new ones come in.
    public static func rows(
        latest: [InboxItem],
        pinned: [InboxItem]?,
        current: [InboxItem]
    ) -> [InboxItem] {
        guard let pinned else {
            return latest
        }
        let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return pinned.map { byID[$0.id] ?? $0 }
    }

    /// Unread rows in the whole inbox: the badge number. It counts the same
    /// rows the popover's All list draws from, and equals the sidebar's
    /// "All" unread count.
    public static func unreadCount(_ items: [InboxItem]) -> Int {
        items.count(where: \.isUnread)
    }

    /// Unread rows in `filter`, across the whole inbox rather than only the
    /// rows the popover lists: the header count.
    public static func unreadCount(_ items: [InboxItem], filter: MenuBarFilter) -> Int {
        unread(items, filter: filter).count
    }

    /// The ids "Mark all read" sends: every unread row in `filter`.
    public static func unreadIDs(_ items: [InboxItem], filter: MenuBarFilter) -> [InboxItem.ID] {
        unread(items, filter: filter).map(\.id)
    }

    /// Opening the popover polls when the rows are older than the shortest
    /// poll interval. In the background LinUI polls every 5 minutes or more,
    /// so this keeps the popover fresh without polling on every open.
    public static func shouldRefreshOnOpen(lastSyncedAt: Date?, now: Date) -> Bool {
        guard let lastSyncedAt else {
            return true
        }
        return now.timeIntervalSince(lastSyncedAt) >= PollConfiguration.shortestInterval
    }

    /// Text next to the menu bar icon. Nil hides it when nothing is unread.
    public static func badgeText(unreadCount: Int) -> String? {
        switch unreadCount {
        case ...0:
            nil
        case 1 ... 99:
            "\(unreadCount)"
        default:
            "99+"
        }
    }

    /// VoiceOver label for the menu bar item.
    public static func accessibilityLabel(unreadCount: Int) -> String {
        switch unreadCount {
        case ...0:
            "LinUI, no unread notifications"
        case 1:
            "LinUI, 1 unread notification"
        default:
            "LinUI, \(unreadCount) unread notifications"
        }
    }
}
