import Foundation

/// Platform-neutral text and routing data for one local notification. The
/// macOS layer copies it into `UNMutableNotificationContent`.
public struct LocalNotificationContent: Equatable, Sendable {
    public static let categoryIdentifier = "linui.inbox-item"
    public static let itemIDKey = "inboxItemID"
    public static let summaryIdentifier = "linui.inbox-summary"

    /// The request identifier. Using the inbox row ID means a repeat post
    /// replaces the banner instead of adding a second one.
    public var identifier: String
    public var itemID: String?
    public var title: String
    public var subtitle: String
    public var body: String
    public var threadIdentifier: String
    public var category: AlertCategory?

    public init(
        identifier: String,
        itemID: String?,
        title: String,
        subtitle: String,
        body: String,
        threadIdentifier: String,
        category: AlertCategory?
    ) {
        self.identifier = identifier
        self.itemID = itemID
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.threadIdentifier = threadIdentifier
        self.category = category
    }

    public init(item: InboxItem) {
        let title = item.issueIdentifier.map { "\($0) \(item.title)" } ?? item.title
        self.init(
            identifier: item.id,
            itemID: item.id,
            title: title,
            subtitle: item.summary,
            body: Self.clipped(item.snippet),
            threadIdentifier: item.projectID ?? "inbox",
            category: AlertCategory.classify(item)
        )
    }

    /// One banner for the rows over the per-poll limit. It carries no item, so
    /// clicking it opens the inbox as it is.
    public static func summary(count: Int) -> LocalNotificationContent {
        LocalNotificationContent(
            identifier: summaryIdentifier,
            itemID: nil,
            title: count == 1 ? "1 more new notification" : "\(count) more new notifications",
            subtitle: "",
            body: "Open LinUI to see the rest of your inbox.",
            threadIdentifier: "inbox",
            category: nil
        )
    }

    static let bodyLimit = 240

    static func clipped(_ text: String) -> String {
        let flattened = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard flattened.count > bodyLimit else {
            return flattened
        }
        return String(flattened.prefix(bodyLimit - 1)) + "…"
    }
}

/// What the person did with a delivered notification.
public enum LocalNotificationAction: Equatable, Sendable {
    case open(itemID: String?)
    case markRead(itemID: String)
    case dismiss

    public static let openIdentifier = "linui.open"
    public static let markReadIdentifier = "linui.mark-read"
    /// `UNNotificationDefaultActionIdentifier`: the person clicked the banner.
    public static let defaultIdentifier = "com.apple.UNNotificationDefaultActionIdentifier"
    /// `UNNotificationDismissActionIdentifier`.
    public static let dismissIdentifier = "com.apple.UNNotificationDismissActionIdentifier"

    public init(actionIdentifier: String, itemID: String?) {
        switch actionIdentifier {
        case Self.markReadIdentifier:
            if let itemID {
                self = .markRead(itemID: itemID)
            } else {
                self = .dismiss
            }
        case Self.dismissIdentifier:
            self = .dismiss
        default:
            // The banner click, the Open button, and any action this build
            // does not know all bring the app forward.
            self = .open(itemID: itemID)
        }
    }
}

/// `linui://inbox/<notification id>` opens the main window on that row.
public enum InboxDeepLink {
    public static let scheme = "linui"
    static let host = "inbox"

    public static func url(itemID: String?) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        if let itemID, !itemID.isEmpty {
            components.path = "/" + itemID
        }
        // Built from fixed parts and a percent-encoded path, so it is a valid URL.
        return components.url ?? URL(fileURLWithPath: "/")
    }

    public enum Target: Equatable, Sendable {
        case inbox
        case item(String)
    }

    /// Returns nil for URLs that are not LinUI inbox links.
    public static func target(from url: URL) -> Target? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == host else {
            return nil
        }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? .inbox : .item(path)
    }
}
