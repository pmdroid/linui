import Foundation

/// Stand-ins the inbox decoder uses when Linear's response has no value.
/// The diagnosis below recognizes a row by them, so both read these.
public enum InboxPlaceholder {
    /// Title of a pull request row: Linear's API sends only an opaque id.
    public static let pullRequestTitle = "Pull request"
    /// Title of a document row: the inbox query asks only for `documentId`.
    public static let documentTitle = "Document"
    /// Actor of a row with neither `actor` nor a named `botActor`.
    public static let actor = Person(id: "linear", displayName: "Linear", avatarURL: nil)

    public static func isActor(_ person: Person) -> Bool {
        person.id == actor.id && person.displayName == actor.displayName
    }
}

/// One field of an inbox row that is nil, empty or a stand-in.
public struct InboxDataFinding: Equatable, Sendable, Codable {
    public enum Problem: String, Equatable, Sendable, Codable {
        /// The value is nil.
        case missing
        /// The value is LinUI's stand-in, not something Linear sent.
        case fallback
        /// The value is an empty string.
        case empty
        /// Linear sent the field, but LinUI's decoder ignores it.
        case dropped
    }

    /// The `InboxItem` property, display field or raw key, such as `title`.
    public var field: String
    public var problem: Problem
    /// What the row shows instead, for fallbacks.
    public var shown: String?
    public var note: String
    /// True when the row should have had this data. These raise the
    /// Missing data badge; the others are only listed in exports.
    public var expected: Bool

    public init(field: String, problem: Problem, shown: String? = nil, note: String, expected: Bool) {
        self.field = field
        self.problem = problem
        self.shown = shown
        self.note = note
        self.expected = expected
    }
}

/// Which of a row's fields are nil or came from a fallback. Debug exports
/// list it per row; with Settings › Developer on, rows with an `expected`
/// finding show a Missing data badge.
public struct InboxItemDiagnosis: Equatable, Sendable, Codable {
    public var findings: [InboxDataFinding]
    /// Every optional `InboxItem` property that is nil. Some are normal
    /// (`readAt` on an unread row); they are listed so nothing is hidden.
    public var nilFields: [String]

    public init(item: InboxItem) {
        findings = Self.findings(for: item)
        nilFields = Self.nilFields(of: item)
    }

    /// True when the row lacks data it should have had.
    public var hasMissingData: Bool {
        findings.contains { $0.expected }
    }

    /// One line per expected finding, for the badge's tooltip.
    public var summary: String {
        findings.filter(\.expected).map { "\($0.field): \($0.note)" }.joined(separator: "\n")
    }

    private static func findings(for item: InboxItem) -> [InboxDataFinding] {
        var result: [InboxDataFinding] = []
        if let title = titleFinding(for: item) {
            result.append(title)
        }
        if InboxPlaceholder.isActor(item.actor) {
            result.append(InboxDataFinding(
                field: "actor",
                problem: .fallback,
                shown: item.actor.displayName,
                note: "Neither actor nor a named botActor came back. "
                    + "The inbox query doesn't ask for externalUserActor.",
                expected: true
            ))
        }
        result += bodyFindings(for: item)
        if NotificationEvent.known[item.type] == nil {
            result.append(InboxDataFinding(
                field: "eventLabel",
                problem: .fallback,
                shown: item.eventLabel,
                note: "Unknown type \"\(item.type)\"; the label comes from the category or keyword fallback.",
                expected: false
            ))
        }
        if item.category == .unknown {
            result.append(InboxDataFinding(
                field: "category",
                problem: .fallback,
                shown: item.category.rawValue,
                note: "__typename missing or not in the schema LinUI knows; the row sorts into Other.",
                expected: false
            ))
        }
        if item.url == nil {
            result.append(InboxDataFinding(
                field: "url",
                problem: .missing,
                note: "No comment, update, issue or project URL came back.",
                expected: false
            ))
        }
        if item.category == .issue, item.projectID == nil {
            result.append(InboxDataFinding(
                field: "projectID",
                problem: .missing,
                note: "Issue row without a project; it sorts into No project.",
                expected: false
            ))
        }
        return result
    }

    private static func titleFinding(for item: InboxItem) -> InboxDataFinding? {
        let title = item.title
        if title.isEmpty {
            return InboxDataFinding(
                field: "title",
                problem: .empty,
                note: "The title is empty.",
                expected: true
            )
        }
        if item.pullRequestID != nil, title == InboxPlaceholder.pullRequestTitle {
            return InboxDataFinding(
                field: "title",
                problem: .fallback,
                shown: title,
                note: "PullRequestNotification carries only pullRequestId; Linear's API has no PR title.",
                expected: true
            )
        }
        if item.category == .document, title == InboxPlaceholder.documentTitle {
            return InboxDataFinding(
                field: "title",
                problem: .fallback,
                shown: title,
                note: "DocumentNotification carries only documentId; no document title came back.",
                expected: true
            )
        }
        if title == item.type {
            return InboxDataFinding(
                field: "title",
                problem: .fallback,
                shown: title,
                note: "No issue, project, update, initiative or document data; the title is the raw type.",
                expected: true
            )
        }
        return nil
    }

    /// Pull request, document, initiative and comment rows should carry text.
    private static func bodyFindings(for item: InboxItem) -> [InboxDataFinding] {
        var result: [InboxDataFinding] = []
        let aboutComment = item.type.localizedCaseInsensitiveContains("comment")
            || [.comment, .reply].contains(item.kind)
        if aboutComment, item.message.comment == nil {
            result.append(InboxDataFinding(
                field: "message.comment",
                problem: .missing,
                note: "A comment notification without the comment.",
                expected: true
            ))
        }
        let bodyCategories: [InboxCategory] = [.pullRequest, .document, .initiative]
        if item.snippet.isEmpty {
            let expected = bodyCategories.contains(item.category) && !aboutComment
            result.append(InboxDataFinding(
                field: "snippet",
                problem: .empty,
                note: expected
                    ? "No comment or update body came back for this \(item.category.rawValue) row."
                    : "No comment or update body.",
                expected: expected
            ))
        }
        return result
    }

    private static func nilFields(of item: InboxItem) -> [String] {
        let optionals: [(String, Any?)] = [
            ("notificationCategory", item.notificationCategory),
            ("readAt", item.readAt),
            ("snoozedUntilAt", item.snoozedUntilAt),
            ("updatedAt", item.updatedAt),
            ("actor.avatarURL", item.actor.avatarURL),
            ("message.comment", item.message.comment),
            ("message.parentComment", item.message.parentComment),
            ("message.projectUpdate", item.message.projectUpdate),
            ("message.reactionEmoji", item.message.reactionEmoji),
            ("issueID", item.issueID),
            ("issueIdentifier", item.issueIdentifier),
            ("projectID", item.projectID),
            ("projectName", item.projectName),
            ("projectColor", item.projectColor),
            ("projectIcon", item.projectIcon),
            ("pullRequestID", item.pullRequestID),
            ("commentID", item.commentID),
            ("commentParentID", item.commentParentID),
            ("url", item.url),
            ("teamID", item.teamID),
            ("teamKey", item.teamKey),
            ("teamName", item.teamName),
            ("issueLabels", item.issueLabels),
            ("actorIsBot", item.actorIsBot),
        ]
        return optionals.filter { $0.1 == nil }.map(\.0)
    }
}

public extension InboxItem {
    var diagnosis: InboxItemDiagnosis {
        InboxItemDiagnosis(item: self)
    }
}
