import Foundation

/// What the app remembers between polls, and between launches, so it alerts
/// once per inbox notification.
///
/// `watermark` is the newest `createdAt` seen so far, in Linear's clock. Rows
/// created well before it are never alerted: they are old rows that scrolled
/// into the first page after newer rows were archived. `seen` holds the IDs
/// near the watermark that were already handled. `alerted` holds the IDs with
/// a banner still in Notification Center, so they can be withdrawn once read.
public struct NotificationLedger: Equatable, Sendable, Codable {
    public var watermark: Date?
    public var seen: [String: Date]
    public var alerted: [String: Date]

    public static let empty = NotificationLedger(watermark: nil, seen: [:], alerted: [:])

    public init(watermark: Date?, seen: [String: Date], alerted: [String: Date]) {
        self.watermark = watermark
        self.seen = seen
        self.alerted = alerted
    }

    /// True until the first poll has been recorded.
    public var needsBaseline: Bool {
        watermark == nil
    }
}

public struct NotificationPlan: Equatable, Sendable {
    /// New rows to alert, oldest first so banners stack in order.
    public var alerts: [InboxItem]
    /// New rows that passed every filter but went over the per-poll limit.
    public var overflowCount: Int
    /// Alerted rows that are now read or snoozed; their banners can go.
    public var withdrawnIDs: [String]
    /// The ledger to persist before posting anything.
    public var ledger: NotificationLedger

    public init(alerts: [InboxItem], overflowCount: Int, withdrawnIDs: [String], ledger: NotificationLedger) {
        self.alerts = alerts
        self.overflowCount = overflowCount
        self.withdrawnIDs = withdrawnIDs
        self.ledger = ledger
    }
}

/// Turns one poll of the inbox into the local notifications to post.
///
/// The first poll after install records what is there and alerts nothing.
/// After that a row is alerted once: when its ID is new, it is unread and not
/// snoozed, it is not older than the watermark minus `grace`, and its
/// category is switched on, and no inbox rule hides it. Rows filtered out are still
/// recorded, so switching a category on or a rule off later does not replay old rows.
/// A banner whose row a rule now hides is withdrawn.
public enum NotificationPlanner {
    /// Covers rows that reach the API slightly out of `createdAt` order.
    public static let grace: TimeInterval = 10 * 60
    /// Banners kept in the ledger for withdrawal before they are forgotten.
    public static let alertRetention: TimeInterval = 14 * 24 * 60 * 60
    public static let maxAlertsPerPoll = 5

    public static func plan(
        items: [InboxItem],
        ledger: NotificationLedger,
        preferences: NotificationPreferences,
        hiddenIDs: Set<String> = [],
        now: Date
    ) -> NotificationPlan {
        var next = ledger
        let newest = items.map(\.createdAt).max()
        let watermark = [ledger.watermark, newest].compactMap(\.self).max()

        guard let previous = ledger.watermark else {
            // First run: everything already in the inbox counts as seen.
            for item in items {
                next.seen[item.id] = item.createdAt
            }
            next.watermark = newest ?? now
            next.seen = pruned(next.seen, watermark: next.watermark)
            return NotificationPlan(alerts: [], overflowCount: 0, withdrawnIDs: [], ledger: next)
        }

        let floor = previous.addingTimeInterval(-grace)
        var fresh: [InboxItem] = []
        for item in items.sorted(by: oldestFirst) where ledger.seen[item.id] == nil {
            next.seen[item.id] = item.createdAt
            guard item.createdAt >= floor, isAlertable(item, now: now), !hiddenIDs.contains(item.id) else {
                continue
            }
            if preferences.allows(AlertCategory.classify(item)) {
                fresh.append(item)
            }
        }

        let alerts = Array(fresh.suffix(maxAlertsPerPoll))
        for item in alerts {
            next.alerted[item.id] = now
        }

        var withdrawn: [String] = []
        for item in items where next.alerted[item.id] != nil
            && (!isAlertable(item, now: now) || hiddenIDs.contains(item.id))
        {
            withdrawn.append(item.id)
            next.alerted[item.id] = nil
        }

        next.watermark = watermark
        next.seen = pruned(next.seen, watermark: watermark)
        let horizon = now.addingTimeInterval(-alertRetention)
        next.alerted = next.alerted.filter { $0.value >= horizon }

        return NotificationPlan(
            alerts: alerts,
            overflowCount: fresh.count - alerts.count,
            withdrawnIDs: withdrawn.sorted(),
            ledger: next
        )
    }

    /// Records a banner the person dismissed through an action, such as Mark read.
    public static func forget(alertFor itemID: String, in ledger: NotificationLedger) -> NotificationLedger {
        var next = ledger
        next.alerted[itemID] = nil
        return next
    }

    static func isAlertable(_ item: InboxItem, now: Date) -> Bool {
        guard item.isUnread else {
            return false
        }
        if let snoozedUntil = item.snoozedUntilAt, snoozedUntil > now {
            return false
        }
        return true
    }

    /// IDs older than the alert floor can never alert again, so they are dropped.
    private static func pruned(_ seen: [String: Date], watermark: Date?) -> [String: Date] {
        guard let watermark else {
            return seen
        }
        let floor = watermark.addingTimeInterval(-grace)
        return seen.filter { $0.value >= floor }
    }

    private static func oldestFirst(_ lhs: InboxItem, _ rhs: InboxItem) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt < rhs.createdAt
        }
        return lhs.id < rhs.id
    }
}
