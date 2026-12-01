import Foundation

/// The groups a person can switch local notifications on and off for in
/// Settings. Coarser than `NotificationKind`, which picks the row icon.
///
/// Linear's reason (`InboxItem.notificationCategory`, a `NotificationCategory`
/// value such as `mentions` or `commentsAndReplies`) decides first. Without a
/// reason this build knows, the row's resolved `NotificationKind` decides.
public enum AlertCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case mentions
    case assignments
    case reviews
    case comments
    case statusChanges
    case other

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .mentions:
            "Mentions"
        case .assignments:
            "Assignments"
        case .reviews:
            "Reviews"
        case .comments:
            "Comments and replies"
        case .statusChanges:
            "Status changes"
        case .other:
            "Other activity"
        }
    }

    public var detail: String {
        switch self {
        case .mentions:
            "Someone mentions you in an issue, comment, or document."
        case .assignments:
            "An issue is assigned to you or taken off you."
        case .reviews:
            "You are asked for a review, or a pull request you follow changes."
        case .comments:
            "New comments and replies on issues you follow."
        case .statusChanges:
            "An issue you follow changes status."
        case .other:
            "Reactions, due dates, project updates, and everything else."
        }
    }

    public static func classify(_ item: InboxItem) -> AlertCategory {
        if let reason = item.notificationCategory, let category = category(forReason: reason) {
            return category
        }
        return category(for: item.kind)
    }

    /// Maps Linear's `NotificationCategory` values. Nil for values this build
    /// does not know (or LinUI's own entity names), so the kind decides.
    static func category(forReason reason: String) -> AlertCategory? {
        switch reason {
        case "mentions":
            .mentions
        case "assignments":
            .assignments
        case "reviews":
            .reviews
        case "commentsAndReplies":
            .comments
        case "statusChanges":
            .statusChanges
        case "appsAndIntegrations", "billing", "customers", "documentChanges", "feed", "loops",
             "postsAndUpdates", "reactions", "reminders", "subscriptions", "system", "triage":
            .other
        default:
            nil
        }
    }

    static func category(for kind: NotificationKind) -> AlertCategory {
        switch kind {
        case .mention:
            .mentions
        case .assigned, .unassigned:
            .assignments
        case .reviewRequested, .pullRequest:
            .reviews
        case .comment, .reply, .resolved:
            .comments
        case .statusChanged:
            .statusChanges
        case .reaction, .created, .edited, .priority, .due, .blocked, .unblocked, .subscribed,
             .reminder, .triage, .sla, .projectUpdate, .project, .document, .initiative,
             .customer, .system, .unknown:
            .other
        }
    }
}

/// Which local notifications the person wants. Stored as the set of
/// categories switched off, so a category added in a later build starts on.
public struct NotificationPreferences: Equatable, Sendable, Codable {
    public var isEnabled: Bool
    public var disabledCategories: Set<AlertCategory>

    public static let standard = NotificationPreferences(isEnabled: true, disabledCategories: [])

    public init(isEnabled: Bool, disabledCategories: Set<AlertCategory>) {
        self.isEnabled = isEnabled
        self.disabledCategories = disabledCategories
    }

    public func allows(_ category: AlertCategory) -> Bool {
        isEnabled && !disabledCategories.contains(category)
    }

    public func isCategoryEnabled(_ category: AlertCategory) -> Bool {
        !disabledCategories.contains(category)
    }

    public mutating func setCategory(_ category: AlertCategory, enabled: Bool) {
        if enabled {
            disabledCategories.remove(category)
        } else {
            disabledCategories.insert(category)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case disabledCategories
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        // Unknown raw values (a category removed in a later build) are dropped
        // instead of failing the whole decode.
        let raw = try container.decodeIfPresent([String].self, forKey: .disabledCategories) ?? []
        disabledCategories = Set(raw.compactMap(AlertCategory.init(rawValue:)))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(disabledCategories.map(\.rawValue).sorted(), forKey: .disabledCategories)
    }
}
