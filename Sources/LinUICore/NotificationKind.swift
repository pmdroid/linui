import Foundation

/// What a notification is about, independent of Linear's exact `type` string.
///
/// The kind picks the row icon and the fallback wording. Linear adds `type`
/// strings over time, so resolution never fails. A known type uses its own entry.
/// An unknown type falls back to Linear's notification `category`, then to
/// words in the type, then to the entity the notification points at.
public enum NotificationKind: String, Equatable, Sendable, Codable, CaseIterable {
    case mention
    case comment
    case reply
    case reaction
    case assigned
    case unassigned
    case created
    case edited
    case statusChanged
    case priority
    case due
    case blocked
    case unblocked
    case subscribed
    case reminder
    case triage
    case resolved
    case sla
    case reviewRequested
    case pullRequest
    case projectUpdate
    case project
    case document
    case initiative
    case customer
    case system
    case unknown

    /// SF Symbol name for the row badge and the detail header.
    public var symbolName: String {
        switch self {
        case .mention: "at"
        case .comment: "bubble.left"
        case .reply: "arrowshape.turn.up.left"
        case .reaction: "face.smiling"
        case .assigned: "person.crop.circle.badge.plus"
        case .unassigned: "person.crop.circle.badge.minus"
        case .created: "plus.circle"
        case .edited: "pencil"
        case .statusChanged: "circle.lefthalf.filled"
        case .priority: "exclamationmark.square"
        case .due: "calendar.badge.clock"
        case .blocked: "xmark.octagon"
        case .unblocked: "checkmark.circle"
        case .subscribed: "bell"
        case .reminder: "alarm"
        case .triage: "tray.and.arrow.down"
        case .resolved: "checkmark.bubble"
        case .sla: "timer"
        case .reviewRequested: "eye"
        case .pullRequest: "arrow.triangle.pull"
        case .projectUpdate: "megaphone"
        case .project: "shippingbox"
        case .document: "doc.text"
        case .initiative: "flag"
        case .customer: "person.2"
        case .system: "gearshape"
        case .unknown: "bell.badge"
        }
    }

    /// Color family for the icon. The SwiftUI layer maps it to a theme color.
    public var tint: NotificationTint {
        switch self {
        case .mention, .reviewRequested, .pullRequest:
            .blue
        case .comment, .reply, .resolved:
            .gray
        case .reaction, .reminder, .due:
            .yellow
        case .assigned, .unassigned, .subscribed, .triage, .customer:
            .purple
        case .created, .unblocked, .statusChanged:
            .green
        case .priority, .blocked, .sla:
            .red
        case .projectUpdate, .project, .initiative:
            .orange
        case .edited, .document, .system, .unknown:
            .gray
        }
    }

    /// Wording used when the exact `type` is unknown. Reads after the actor's name.
    public var fallbackLabel: String {
        switch self {
        case .mention: "mentioned you"
        case .comment: "commented"
        case .reply: "replied"
        case .reaction: "reacted"
        case .assigned: "assigned you"
        case .unassigned: "unassigned you"
        case .created: "created"
        case .edited: "made a change"
        case .statusChanged: "changed the status"
        case .priority: "changed the priority"
        case .due: "set a due date"
        case .blocked: "flagged a blocker"
        case .unblocked: "removed a blocker"
        case .subscribed: "subscribed you"
        case .reminder: "sent a reminder"
        case .triage: "sent to triage"
        case .resolved: "resolved a thread"
        case .sla: "updated the SLA"
        case .reviewRequested: "requested your review"
        case .pullRequest: "updated a pull request"
        case .projectUpdate: "posted an update"
        case .project: "updated the project"
        case .document: "updated a document"
        case .initiative: "updated an initiative"
        case .customer: "updated a customer request"
        case .system: "sent a notification"
        case .unknown: "sent a notification"
        }
    }
}

public enum NotificationTint: String, Equatable, Sendable, CaseIterable {
    case blue
    case gray
    case yellow
    case purple
    case green
    case red
    case orange
}

/// Kind and wording for one notification.
public struct NotificationEvent: Equatable, Sendable {
    public var kind: NotificationKind
    /// Verb phrase that follows the actor's name, such as "mentioned you".
    public var label: String

    public init(kind: NotificationKind, label: String) {
        self.kind = kind
        self.label = label
    }

    /// Resolves a Linear notification into a kind and a one-line label.
    ///
    /// - Parameters:
    ///   - type: Linear's free-form `type` string, such as `issueNewComment`.
    ///   - notificationCategory: Linear's raw `category` value, such as `mentions`.
    ///   - category: the entity bucket LinUI already resolved.
    ///   - hasParentComment: true when the comment is a reply in a thread.
    ///   - reactionEmoji: the emoji of a reaction notification.
    public static func resolve(
        type: String,
        notificationCategory: String? = nil,
        category: InboxCategory = .unknown,
        hasParentComment: Bool = false,
        reactionEmoji: String? = nil
    ) -> NotificationEvent {
        var event = known[type] ?? fallback(
            type: type,
            notificationCategory: notificationCategory,
            category: category
        )
        if hasParentComment, event.kind == .comment {
            event = NotificationEvent(kind: .reply, label: "replied")
        }
        if event.kind == .reaction, let emoji = reactionEmoji?.trimmingCharacters(in: .whitespaces),
           !emoji.isEmpty
        {
            event.label = event.label.replacingOccurrences(of: "reacted", with: "reacted \(emoji)")
        }
        return event
    }

    /// Notification `type` strings Linear documents or that the LinUI spike saw.
    public static let known: [String: NotificationEvent] = {
        let table: [(String, NotificationEvent)] = [
            // Issues
            entry("issueMention", .mention, "mentioned you"),
            entry("issueCommentMention", .mention, "mentioned you in a comment"),
            entry("issueComment", .comment, "commented"),
            entry("issueNewComment", .comment, "commented"),
            entry("issueCommentReaction", .reaction, "reacted to your comment"),
            entry("issueEmojiReaction", .reaction, "reacted to the issue"),
            entry("issueReaction", .reaction, "reacted to the issue"),
            entry("issueAssignedToYou", .assigned, "assigned you"),
            entry("issueUnassignedFromYou", .unassigned, "unassigned you"),
            entry("issueCreated", .created, "created the issue"),
            entry("issueTitleChanged", .edited, "renamed the issue"),
            entry("issueStatusChanged", .statusChanged, "changed the status"),
            entry("issueStatusChangedAll", .statusChanged, "changed the status"),
            entry("issueStatusChangedDone", .statusChanged, "completed the issue"),
            entry("issuePriorityUrgent", .priority, "marked it urgent"),
            entry("issueDue", .due, "is due soon"),
            entry("issueBlocking", .blocked, "is blocking an issue"),
            entry("issueUnblocked", .unblocked, "is no longer blocked"),
            entry("issueSubscribed", .subscribed, "subscribed you"),
            entry("issueReminder", .reminder, "reminded you"),
            entry("issueAddedToView", .subscribed, "added the issue to a view"),
            entry("issueAddedToTriage", .triage, "sent the issue to triage"),
            entry("issueThreadResolved", .resolved, "resolved a thread"),
            entry("issueSlaBreached", .sla, "breached its SLA"),
            entry("issueSlaHighRisk", .sla, "is at risk of breaching its SLA"),
            entry("issueReviewRequested", .reviewRequested, "requested your review"),
            // Projects
            entry("projectUpdateCreated", .projectUpdate, "posted a project update"),
            entry("projectUpdateMentionPrompt", .reminder, "asked for a project update"),
            entry("projectUpdatePrompt", .reminder, "asked for a project update"),
            entry("projectUpdateReaction", .reaction, "reacted to a project update"),
            entry("projectUpdateNewComment", .comment, "commented on a project update"),
            entry("projectUpdateCommentMention", .mention, "mentioned you in a project update"),
            entry("projectUpdateCommentReaction", .reaction, "reacted to your comment"),
            entry("projectAddedAsMember", .assigned, "added you to the project"),
            entry("projectAddedAsLead", .assigned, "made you project lead"),
            entry("projectMilestoneCreated", .project, "added a milestone"),
            // Documents
            entry("documentMention", .mention, "mentioned you in a document"),
            entry("documentNewComment", .comment, "commented on a document"),
            entry("documentCommentMention", .mention, "mentioned you in a document"),
            entry("documentCommentReaction", .reaction, "reacted to your comment"),
            entry("documentContentChange", .document, "edited a document"),
            entry("documentReminder", .reminder, "reminded you about a document"),
            // Initiatives
            entry("initiativeUpdateCreated", .projectUpdate, "posted an initiative update"),
            entry("initiativeAddedAsOwner", .assigned, "made you initiative owner"),
            entry("initiativeUpdatePrompt", .reminder, "asked for an initiative update"),
            // Pull requests
            entry("pullRequestReviewRequested", .reviewRequested, "requested your review"),
            entry("pullRequestComment", .comment, "commented on the pull request"),
            entry("pullRequestApproved", .pullRequest, "approved the pull request"),
            entry("pullRequestChangesRequested", .pullRequest, "requested changes"),
            entry("pullRequestMerged", .pullRequest, "merged the pull request"),
            // Workspace
            entry("oauthClientApprovalCreated", .system, "requested an app approval"),
            entry("system", .system, "sent a notification"),
        ]
        var result: [String: NotificationEvent] = [:]
        for (type, event) in table {
            result[type] = event
        }
        return result
    }()

    private static func entry(
        _ type: String,
        _ kind: NotificationKind,
        _ label: String
    ) -> (String, NotificationEvent) {
        (type, NotificationEvent(kind: kind, label: label))
    }

    private static func fallback(
        type: String,
        notificationCategory: String?,
        category: InboxCategory
    ) -> NotificationEvent {
        if let raw = notificationCategory, let kind = categoryKinds[raw] {
            return NotificationEvent(kind: kind, label: kind.fallbackLabel)
        }
        let words = Set(camelCaseWords(type))
        if let kind = keywordKinds.first(where: { !words.isDisjoint(with: $0.words) })?.kind {
            return NotificationEvent(kind: kind, label: kind.fallbackLabel)
        }
        // Nothing recognizable: keep Linear's own words so the row stays truthful.
        let kind = entityKind(category)
        return NotificationEvent(kind: kind, label: humanized(type) ?? kind.fallbackLabel)
    }

    /// Every `NotificationCategory` value in Linear's schema (17, per the PAS-3016 spike).
    static let categoryKinds: [String: NotificationKind] = [
        "mentions": .mention,
        "reactions": .reaction,
        "commentsAndReplies": .comment,
        "assignments": .assigned,
        "statusChanges": .statusChanged,
        "reminders": .reminder,
        "triage": .triage,
        "reviews": .reviewRequested,
        "postsAndUpdates": .projectUpdate,
        "documentChanges": .document,
        "subscriptions": .subscribed,
        "system": .system,
        "appsAndIntegrations": .system,
        "billing": .system,
        "customers": .customer,
        "feed": .projectUpdate,
        "loops": .subscribed,
    ]

    /// Ordered so the more specific word wins, such as "unassigned" over "assigned".
    private static let keywordKinds: [(words: Set<String>, kind: NotificationKind)] = [
        (["mention", "mentioned"], .mention),
        (["reaction", "reacted", "emoji"], .reaction),
        (["reply", "replied"], .reply),
        (["comment", "commented"], .comment),
        (["unassigned", "unassign"], .unassigned),
        (["assigned", "assign", "lead", "owner", "member"], .assigned),
        (["review", "reviews"], .reviewRequested),
        (["status", "done", "completed", "canceled"], .statusChanged),
        (["priority", "urgent"], .priority),
        (["due", "overdue"], .due),
        (["unblocked"], .unblocked),
        (["blocking", "blocked", "blocker"], .blocked),
        (["reminder", "remind", "prompt"], .reminder),
        (["triage"], .triage),
        (["resolved"], .resolved),
        (["sla"], .sla),
        (["customer", "customers"], .customer),
        (["subscribed", "subscription", "view"], .subscribed),
        (["created", "new"], .created),
        (["changed", "edited", "renamed", "change", "content"], .edited),
        (["update", "updated"], .projectUpdate),
    ]

    private static func entityKind(_ category: InboxCategory) -> NotificationKind {
        switch category {
        case .pullRequest: .pullRequest
        case .project: .project
        case .document: .document
        case .initiative: .initiative
        case .system: .system
        case .issue, .unknown: .unknown
        }
    }

    private static let entityWords: Set<String> = [
        "issue", "project", "document", "initiative", "pull", "request", "update",
    ]

    /// "issueSomethingNew" becomes "something new". Nil when nothing is left.
    static func humanized(_ type: String) -> String? {
        var words = camelCaseWords(type)
        while let first = words.first, entityWords.contains(first), words.count > 1 {
            words.removeFirst()
        }
        let text = words.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// Lowercased words of a camelCase or snake_case identifier.
    static func camelCaseWords(_ value: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previous: Character?
        for character in value {
            if character == "_" || character == "-" || character == " " || character == "." {
                if !current.isEmpty {
                    words.append(current)
                }
                current = ""
                previous = nil
                continue
            }
            let boundary = character.isUppercase && previous.map { $0.isLowercase || $0.isNumber } == true
            if boundary, !current.isEmpty {
                words.append(current)
                current = ""
            }
            current.append(character)
            previous = character
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words.map { $0.lowercased() }
    }
}
