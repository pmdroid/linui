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
}

/// What the menu bar shows: the newest rows for a filter, the unread total
/// for the badge, and the rows "Mark all read" sends to Linear.
public enum MenuBarFeed {
    /// Rows the popover lists at most.
    public static let defaultLimit = 8

    /// The newest `limit` rows that match `filter`, newest first. Ties keep
    /// the sidebar's order (by id).
    public static func latest(
        _ items: [InboxItem],
        filter: MenuBarFilter,
        limit: Int = defaultLimit
    ) -> [InboxItem] {
        let matching = items.filter(filter.matches)
        let sorted = matching.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id < rhs.id
        }
        return Array(sorted.prefix(max(limit, 0)))
    }

    /// Unread rows in the whole inbox. This is the badge number and equals the
    /// sidebar's "All" unread count.
    public static func unreadCount(_ items: [InboxItem]) -> Int {
        items.count(where: \.isUnread)
    }

    /// Unread rows in `filter`, across the whole inbox rather than only the
    /// rows the popover lists.
    public static func unreadCount(_ items: [InboxItem], filter: MenuBarFilter) -> Int {
        items.count { $0.isUnread && filter.matches($0) }
    }

    /// The ids "Mark all read" sends: every unread row in `filter`.
    public static func unreadIDs(_ items: [InboxItem], filter: MenuBarFilter) -> [InboxItem.ID] {
        items.filter { $0.isUnread && filter.matches($0) }.map(\.id)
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
