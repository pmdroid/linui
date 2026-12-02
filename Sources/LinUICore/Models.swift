import Foundation

public struct Person: Equatable, Sendable, Hashable, Codable {
    public var id: String
    public var displayName: String
    public var avatarURL: URL?

    public init(id: String, displayName: String, avatarURL: URL?) {
        self.id = id
        self.displayName = displayName
        self.avatarURL = avatarURL
    }

    public var initials: String {
        let parts = displayName.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first)
        let value = String(letters)
        return value.isEmpty ? "?" : value.uppercased()
    }
}

/// What a notification is about. It decides the sidebar bucket.
///
/// This is not Linear's `Notification.category`, which says why you were
/// notified (`mentions`, `assignments`, ...) and is kept in
/// `InboxItem.notificationCategory`. It comes from the GraphQL `__typename`
/// of the inbox node.
public enum InboxCategory: String, Equatable, Sendable, Codable, CaseIterable {
    case issue
    case project
    case pullRequest
    case document
    case initiative
    case system
    case unknown

    /// Concrete `Notification` types that are neither issue, project, pull
    /// request, document nor initiative rows. From Linear's published schema.
    public static let systemTypenames: Set<String> = [
        "AgentSessionNotification",
        "CustomerNeedNotification",
        "CustomerNotification",
        "OauthClientApprovalNotification",
        "PostNotification",
        "ProductAnnouncementNotification",
        "UsageAlertNotification",
        "WelcomeMessageNotification",
        "WorkflowDefinitionNotification",
        "WorkspaceAnnouncementNotification",
    ]

    /// Maps a GraphQL `__typename` to a category. Types the schema did not
    /// list when this was written become `.unknown`, which sorts into Other.
    public init(typename: String) {
        switch typename {
        case "IssueNotification":
            self = .issue
        case "ProjectNotification":
            self = .project
        case "PullRequestNotification":
            self = .pullRequest
        case "DocumentNotification":
            self = .document
        case "InitiativeNotification":
            self = .initiative
        default:
            self = Self.systemTypenames.contains(typename) ? .system : .unknown
        }
    }
}

/// One piece of text inside a notification: a comment, its parent, or a project update.
public struct MessageBody: Equatable, Sendable, Codable {
    public var author: Person?
    /// Markdown source as Linear sends it.
    public var body: String
    public var createdAt: Date?
    public var url: URL?

    public init(author: Person? = nil, body: String, createdAt: Date? = nil, url: URL? = nil) {
        self.author = author
        self.body = body
        self.createdAt = createdAt
        self.url = url
    }

    public var document: MarkdownDocument {
        MarkdownDocument(parsing: body)
    }
}

/// The full content Linear attaches to a notification.
public struct NotificationMessage: Equatable, Sendable, Codable {
    /// The comment that triggered the notification, or the comment that was reacted to.
    public var comment: MessageBody?
    /// The comment `comment` replies to, when it is part of a thread.
    public var parentComment: MessageBody?
    public var projectUpdate: MessageBody?
    public var reactionEmoji: String?

    public init(
        comment: MessageBody? = nil,
        parentComment: MessageBody? = nil,
        projectUpdate: MessageBody? = nil,
        reactionEmoji: String? = nil
    ) {
        self.comment = comment
        self.parentComment = parentComment
        self.projectUpdate = projectUpdate
        self.reactionEmoji = reactionEmoji
    }

    /// The text a list row previews: the comment, else the project update.
    public var primary: MessageBody? {
        comment ?? projectUpdate
    }

    public var isEmpty: Bool {
        comment == nil && parentComment == nil && projectUpdate == nil && reactionEmoji == nil
    }
}

public struct InboxItem: Equatable, Sendable, Identifiable, Codable {
    public var id: String
    public var type: String
    public var category: InboxCategory
    /// Linear's raw `category` string, such as `mentions`. Used for the icon when `type` is unknown.
    public var notificationCategory: String?
    public var readAt: Date?
    public var snoozedUntilAt: Date?
    public var createdAt: Date
    /// Linear's `updatedAt`: changes whenever the notification does. Nil for
    /// rows cached by an older build and for sample rows.
    public var updatedAt: Date?
    public var actor: Person
    public var title: String
    public var message: NotificationMessage
    public var issueID: String?
    public var issueIdentifier: String?
    public var priority: Int?
    public var priorityLabel: String?
    public var projectID: String?
    public var projectName: String?
    /// Linear's project color, a hex string such as `#5E6AD2`.
    public var projectColor: String?
    /// Linear's project icon: an emoji or the name of one of Linear's icons.
    public var projectIcon: String?
    public var pullRequestID: String?
    /// The comment the notification is about, for comment and mention rows.
    public var commentID: String?
    /// That comment's parent when the comment is itself a reply.
    public var commentParentID: String?
    public var agentSessionID: String?
    public var agentName: String?
    /// Where the notification points in Linear: the comment, update, issue or project.
    public var url: URL?
    /// The issue's Linear team, for issue rows.
    public var teamID: String?
    public var teamKey: String?
    public var teamName: String?
    /// The issue's labels, for issue rows. Nil when they weren't loaded
    /// (rows cached by an older build, project rows), so label rules skip them.
    public var issueLabels: [IssueLabel]?
    /// True when an integration or bot sent the notification instead of a person.
    public var actorIsBot: Bool?

    public init(
        id: String,
        type: String,
        category: InboxCategory,
        notificationCategory: String? = nil,
        readAt: Date? = nil,
        snoozedUntilAt: Date? = nil,
        createdAt: Date,
        updatedAt: Date? = nil,
        actor: Person,
        title: String,
        message: NotificationMessage = NotificationMessage(),
        issueID: String? = nil,
        issueIdentifier: String? = nil,
        priority: Int? = nil,
        priorityLabel: String? = nil,
        projectID: String? = nil,
        projectName: String? = nil,
        projectColor: String? = nil,
        projectIcon: String? = nil,
        pullRequestID: String? = nil,
        commentID: String? = nil,
        commentParentID: String? = nil,
        url: URL? = nil,
        teamID: String? = nil,
        teamKey: String? = nil,
        teamName: String? = nil,
        issueLabels: [IssueLabel]? = nil,
        actorIsBot: Bool? = nil,
        agentSessionID: String? = nil,
        agentName: String? = nil
    ) {
        self.id = id
        self.type = type
        self.category = category
        self.notificationCategory = notificationCategory
        self.readAt = readAt
        self.snoozedUntilAt = snoozedUntilAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.actor = actor
        self.title = title
        self.message = message
        self.issueID = issueID
        self.issueIdentifier = issueIdentifier
        self.priority = priority
        self.priorityLabel = priorityLabel
        self.projectID = projectID
        self.projectName = projectName
        self.projectColor = projectColor
        self.projectIcon = projectIcon
        self.pullRequestID = pullRequestID
        self.commentID = commentID
        self.commentParentID = commentParentID
        self.url = url
        self.teamID = teamID
        self.teamKey = teamKey
        self.teamName = teamName
        self.issueLabels = issueLabels
        self.actorIsBot = actorIsBot
        self.agentSessionID = agentSessionID
        self.agentName = agentName
    }

    /// Where a reply to the notified comment goes: the top of its thread.
    /// Nil when the notification is not about an issue comment.
    public var replyTarget: ReplyTarget? {
        guard let issueID, let commentID else {
            return nil
        }
        return ReplyTarget(issueID: issueID, parentID: commentParentID ?? commentID)
    }

    public var isUnread: Bool {
        readAt == nil
    }

    /// The version of the row: `updatedAt`, or `createdAt`
    /// when Linear's `updatedAt` isn't known.
    public var revision: Date {
        updatedAt ?? createdAt
    }

    /// Icon kind and the verb phrase that follows the actor's name.
    public var event: NotificationEvent {
        NotificationEvent.resolve(
            type: type,
            notificationCategory: notificationCategory,
            category: category,
            hasParentComment: message.parentComment != nil || commentParentID != nil,
            reactionEmoji: message.reactionEmoji
        )
    }

    public var kind: NotificationKind {
        event.kind
    }

    /// Human label for Linear's free-form `type` string, such as "mentioned you".
    public var eventLabel: String {
        guard opensAgentSession else { return event.label }
        if kind == .mention {
            return "mentioned you in agent session"
        }
        if commentParentID != nil || message.parentComment != nil {
            return "replied in agent session"
        }
        if type.localizedCaseInsensitiveContains("awaitingInput") || type
            .localizedCaseInsensitiveContains("elicitation")
        {
            return "needs input in agent session"
        }
        return "updated agent session"
    }

    /// One line of plain text from the message, for the list row. Empty when there is no body.
    public var snippet: String {
        guard let body = (opensAgentSession ? visibleComment : message.primary)?.body, !body.isEmpty else {
            return ""
        }
        // A row shows one line, so a long message only needs its opening.
        return MarkdownDocument(parsing: String(body.prefix(600))).plainText
    }

    /// The row's one-line summary, such as "Maya Chen mentioned you".
    public var summary: String {
        "\(eventActorName) \(eventLabel)"
    }
}

public enum InboxBucketID: Hashable, Sendable {
    case home
    case all
    case project(String)
    case noProject
    case reviews
    case other
    /// Rows a mute rule hides. Not part of All, the projects or Reviews.
    case muted
}

public struct InboxBucket: Equatable, Sendable, Identifiable {
    public var id: InboxBucketID
    public var name: String
    public var items: [InboxItem]
    /// Project buckets only: the sidebar marker built from the project's
    /// color and icon. Nil for All, No project, Reviews, Other, and Muted.
    public var glyph: ProjectGlyph?
    /// Rows in `items` a `.silence` rule mutes, as in a muted project: listed,
    /// but not counted as unread.
    public var silencedIDs: Set<String>

    public init(
        id: InboxBucketID,
        name: String,
        items: [InboxItem],
        glyph: ProjectGlyph? = nil,
        silencedIDs: Set<String> = []
    ) {
        self.id = id
        self.name = name
        self.items = items
        self.glyph = glyph
        self.silencedIDs = silencedIDs
    }

    /// Unread rows in `items`, leaving out silenced ones. The sidebar badge
    /// and the list header both read this.
    public var unreadCount: Int {
        silencedIDs.isEmpty ? items.count(where: \.isUnread)
            : items.count { $0.isUnread && !silencedIDs.contains($0.id) }
    }

    public func isSilenced(_ id: InboxItem.ID) -> Bool {
        silencedIDs.contains(id)
    }

    /// Newest `createdAt` in the bucket. Projects are sorted by it.
    public var latestActivity: Date? {
        items.map(\.createdAt).max()
    }
}

public struct InboxOutline: Equatable, Sendable {
    public var all: InboxBucket
    public var projects: [InboxBucket]
    public var noProject: InboxBucket?
    public var reviews: InboxBucket?
    public var other: InboxBucket?
    /// Linear rows a mute rule hides, newest first. Always present, so the
    /// sidebar can show it empty. Its rows are in no other bucket, so no
    /// other unread count includes them.
    public var muted: InboxBucket

    public init(
        all: InboxBucket,
        projects: [InboxBucket],
        noProject: InboxBucket?,
        reviews: InboxBucket?,
        other: InboxBucket?,
        muted: InboxBucket = InboxBucket(id: .muted, name: "Muted", items: [])
    ) {
        self.all = all
        self.projects = projects
        self.noProject = noProject
        self.reviews = reviews
        self.other = other
        self.muted = muted
    }

    /// The most specific bucket holding the row: its project, No project,
    /// Reviews, or Other. Falls back to All, then Muted, and nil when the
    /// row is gone.
    public func bucketID(containing itemID: String) -> InboxBucketID? {
        let specific = projects + [noProject, reviews, other].compactMap(\.self)
        if let bucket = specific.first(where: { $0.items.contains { $0.id == itemID } }) {
            return bucket.id
        }
        if all.items.contains(where: { $0.id == itemID }) {
            return .all
        }
        return muted.items.contains { $0.id == itemID } ? .muted : nil
    }

    public func bucket(id: InboxBucketID) -> InboxBucket? {
        switch id {
        case .home:
            nil
        case .all:
            all
        case .project:
            projects.first { $0.id == id }
        case .noProject:
            noProject
        case .reviews:
            reviews
        case .other:
            other
        case .muted:
            muted
        }
    }
}
