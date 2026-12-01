import Foundation

/// One row of the Muted bucket: a Linear notification or a GitHub review
/// request that a mute rule hides.
public struct MutedEntry: Equatable, Sendable, Identifiable {
    public enum Content: Equatable, Sendable {
        case notification(InboxItem)
        case review(ReviewRow)
    }

    public var content: Content
    /// The rule that hides the row.
    public var ruleID: InboxRule.ID

    public init(content: Content, ruleID: InboxRule.ID) {
        self.content = content
        self.ruleID = ruleID
    }

    /// The notification id or the `ReviewRow.id`. It is also the key
    /// `InboxRules.showAnyway(id:)` takes.
    public var id: String {
        switch content {
        case let .notification(item):
            item.id
        case let .review(row):
            row.id
        }
    }

    /// When the notification arrived, or when the pull request last changed.
    public var date: Date {
        switch content {
        case let .notification(item):
            item.createdAt
        case let .review(row):
            row.pullRequest.updatedAt
        }
    }

    public var isUnread: Bool {
        switch content {
        case let .notification(item):
            item.isUnread
        case let .review(row):
            row.isUnread
        }
    }

    public var notification: InboxItem? {
        if case let .notification(item) = content {
            return item
        }
        return nil
    }

    public var review: ReviewRow? {
        if case let .review(row) = content {
            return row
        }
        return nil
    }
}

/// The rows one rule hides, for the Muted list's By rule view.
public struct MutedGroup: Equatable, Sendable, Identifiable {
    public var ruleID: InboxRule.ID
    /// Nil when the rule is gone, which only happens between a rules edit
    /// and the next evaluation.
    public var rule: InboxRule?
    public var entries: [MutedEntry]

    public var id: InboxRule.ID {
        ruleID
    }

    public var name: String {
        guard let rule else {
            return "Removed rule"
        }
        return rule.name.isEmpty ? "Untitled rule" : rule.name
    }
}

/// Everything the mute rules hide, from both sources: Linear rows from
/// `InboxController` and Review requested rows from `ReviewQueueSync`.
///
/// Rows archived by a rule are not here. They leave the inbox through
/// Linear's own archive, like any other archived notification.
public struct MutedInbox: Equatable, Sendable {
    /// Newest first.
    public private(set) var entries: [MutedEntry]
    /// One group per rule that hides something, in the order the rules
    /// apply. Rows inside a group are newest first.
    public private(set) var groups: [MutedGroup]

    /// - Parameters:
    ///   - notifications: Linear rows a mute rule hides.
    ///   - notificationRules: notification id → id of the rule that hides it
    ///     (`InboxRuleOutcome.muted`).
    ///   - reviews: Review requested rows a rule hides.
    ///   - reviewRules: `ReviewRow.id` → rule id (`ReviewQueueFilterResult.mutedBy`).
    ///   - rules: the rules in the order they apply, for names and grouping.
    public init(
        notifications: [InboxItem],
        notificationRules: [String: InboxRule.ID],
        reviews: [ReviewRow] = [],
        reviewRules: [ReviewRow.ID: InboxRule.ID] = [:],
        rules: [InboxRule]
    ) {
        let linear = notifications.compactMap { item in
            notificationRules[item.id].map { MutedEntry(content: .notification(item), ruleID: $0) }
        }
        let github = reviews.compactMap { row in
            reviewRules[row.id].map { MutedEntry(content: .review(row), ruleID: $0) }
        }
        let sorted = (linear + github).sorted { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date > rhs.date
            }
            return lhs.id < rhs.id
        }
        entries = sorted
        groups = Self.group(sorted, rules: rules)
    }

    public static let empty = MutedInbox(notifications: [], notificationRules: [:], rules: [])

    /// The number the sidebar shows next to Muted.
    public var count: Int {
        entries.count
    }

    public var unreadCount: Int {
        entries.count(where: \.isUnread)
    }

    public var isEmpty: Bool {
        entries.isEmpty
    }

    public func entry(id: MutedEntry.ID) -> MutedEntry? {
        entries.first { $0.id == id }
    }

    public func rule(for entryID: MutedEntry.ID) -> InboxRule? {
        groups.first { group in group.entries.contains { $0.id == entryID } }?.rule
    }

    private static func group(_ entries: [MutedEntry], rules: [InboxRule]) -> [MutedGroup] {
        var byRule: [InboxRule.ID: [MutedEntry]] = [:]
        for entry in entries {
            byRule[entry.ruleID, default: []].append(entry)
        }
        let known = rules.compactMap { rule in
            byRule[rule.id].map { MutedGroup(ruleID: rule.id, rule: rule, entries: $0) }
        }
        let knownIDs = Set(rules.map(\.id))
        let orphans = byRule.keys.filter { !knownIDs.contains($0) }.sorted().map { id in
            MutedGroup(ruleID: id, rule: nil, entries: byRule[id] ?? [])
        }
        return known + orphans
    }
}

/// How the Muted list is laid out.
public enum MutedListMode: String, Equatable, Hashable, Sendable, CaseIterable, Identifiable {
    /// One section per rule.
    case byRule
    /// One list, newest first.
    case all

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .byRule:
            "By rule"
        case .all:
            "All"
        }
    }
}

public extension MutedInbox {
    /// The rows in the order the list shows them, for keyboard navigation
    /// and for picking the next row when one leaves.
    func orderedEntries(_ mode: MutedListMode) -> [MutedEntry] {
        switch mode {
        case .byRule:
            groups.flatMap(\.entries)
        case .all:
            entries
        }
    }

    /// The row to select after `removed` leave the list: the next row below
    /// the current one that stays, else the closest one above, else nothing.
    func next(
        after current: MutedEntry.ID?,
        mode: MutedListMode,
        removing removed: Set<MutedEntry.ID>
    ) -> MutedEntry.ID? {
        guard let current, removed.contains(current) else {
            return current
        }
        let ids = orderedEntries(mode).map(\.id)
        guard let index = ids.firstIndex(of: current) else {
            return ids.first { !removed.contains($0) }
        }
        if let below = ids[index...].first(where: { !removed.contains($0) }) {
            return below
        }
        return ids[..<index].last { !removed.contains($0) }
    }
}

public extension InboxRule {
    /// Why the Muted detail pane says this rule hid a row.
    var mutedExplanation: String {
        if id == Self.teamReviewRequestsID {
            return "GitHub asked one of your teams, usually a CODEOWNERS team, to review this pull "
                + "request, but not you by name. Show anyway brings it back; the rule stays on for "
                + "other team requests."
        }
        return "This rule hides notifications that match: \(conditions.summary). Show anyway brings "
            + "this item back; the rule stays on for everything else it matches."
    }
}
