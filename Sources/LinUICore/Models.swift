import Foundation

public struct Person: Equatable, Sendable, Hashable {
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

public enum InboxCategory: String, Equatable, Sendable, Codable, CaseIterable {
    case issue
    case project
    case pullRequest
    case document
    case initiative
    case system
    case unknown
}

public struct InboxItem: Equatable, Sendable, Identifiable {
    public var id: String
    public var type: String
    public var category: InboxCategory
    public var readAt: Date?
    public var snoozedUntilAt: Date?
    public var createdAt: Date
    public var actor: Person
    public var title: String
    public var snippet: String
    public var issueID: String?
    public var issueIdentifier: String?
    public var projectID: String?
    public var projectName: String?
    public var pullRequestID: String?
    /// The comment the notification is about, for comment and mention rows.
    public var commentID: String?
    /// That comment's parent when the comment is itself a reply.
    public var commentParentID: String?

    public init(
        id: String,
        type: String,
        category: InboxCategory,
        readAt: Date? = nil,
        snoozedUntilAt: Date? = nil,
        createdAt: Date,
        actor: Person,
        title: String,
        snippet: String,
        issueID: String? = nil,
        issueIdentifier: String? = nil,
        projectID: String? = nil,
        projectName: String? = nil,
        pullRequestID: String? = nil,
        commentID: String? = nil,
        commentParentID: String? = nil
    ) {
        self.id = id
        self.type = type
        self.category = category
        self.readAt = readAt
        self.snoozedUntilAt = snoozedUntilAt
        self.createdAt = createdAt
        self.actor = actor
        self.title = title
        self.snippet = snippet
        self.issueID = issueID
        self.issueIdentifier = issueIdentifier
        self.projectID = projectID
        self.projectName = projectName
        self.pullRequestID = pullRequestID
        self.commentID = commentID
        self.commentParentID = commentParentID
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

    /// Human label for Linear's free-form `type` string. Unknown values stay as sent.
    public var eventLabel: String {
        switch type {
        case "issueMention":
            "mentioned you"
        case "issueComment":
            "commented"
        case "issueStatusChanged":
            "changed status"
        case "issueReviewRequested":
            "Review requested"
        case "projectUpdateCreated":
            "Project update"
        case "pullRequestReviewRequested":
            "Review requested"
        default:
            type
        }
    }
}

public struct IssueLabel: Equatable, Sendable, Hashable, Identifiable {
    public var name: String
    public var color: String

    public var id: String {
        name
    }

    public init(name: String, color: String) {
        self.name = name
        self.color = color
    }
}

public struct IssueComment: Equatable, Sendable, Identifiable {
    public var id: String
    public var body: String
    public var createdAt: Date
    public var url: URL?
    public var parentID: String?
    public var author: Person

    public init(
        id: String,
        body: String,
        createdAt: Date,
        url: URL?,
        parentID: String?,
        author: Person
    ) {
        self.id = id
        self.body = body
        self.createdAt = createdAt
        self.url = url
        self.parentID = parentID
        self.author = author
    }
}

public struct IssueDetail: Equatable, Sendable, Identifiable {
    public var id: String
    public var identifier: String
    public var title: String
    public var url: URL
    public var descriptionText: String
    public var priorityLabel: String?
    public var dueDate: String?
    public var stateName: String
    public var stateType: String
    public var stateColor: String
    public var assignee: Person?
    public var labels: [IssueLabel]
    public var projectName: String?
    public var teamKey: String
    public var comments: [IssueComment]
    /// Links on the issue, including GitHub pull requests.
    public var attachments: [IssueAttachment]

    public init(
        id: String,
        identifier: String,
        title: String,
        url: URL,
        descriptionText: String,
        priorityLabel: String?,
        dueDate: String?,
        stateName: String,
        stateType: String,
        stateColor: String,
        assignee: Person?,
        labels: [IssueLabel],
        projectName: String?,
        teamKey: String,
        comments: [IssueComment],
        attachments: [IssueAttachment] = []
    ) {
        self.id = id
        self.identifier = identifier
        self.title = title
        self.url = url
        self.descriptionText = descriptionText
        self.priorityLabel = priorityLabel
        self.dueDate = dueDate
        self.stateName = stateName
        self.stateType = stateType
        self.stateColor = stateColor
        self.assignee = assignee
        self.labels = labels
        self.projectName = projectName
        self.teamKey = teamKey
        self.comments = comments
        self.attachments = attachments
    }
}

public enum InboxBucketID: Hashable, Sendable {
    case all
    case project(String)
    case noProject
    case reviews
    case other
}

public struct InboxBucket: Equatable, Sendable, Identifiable {
    public var id: InboxBucketID
    public var name: String
    public var items: [InboxItem]

    public init(id: InboxBucketID, name: String, items: [InboxItem]) {
        self.id = id
        self.name = name
        self.items = items
    }

    public var unreadCount: Int {
        items.count(where: \.isUnread)
    }
}

public struct InboxOutline: Equatable, Sendable {
    public var all: InboxBucket
    public var projects: [InboxBucket]
    public var noProject: InboxBucket?
    public var reviews: InboxBucket?
    public var other: InboxBucket?

    public init(
        all: InboxBucket,
        projects: [InboxBucket],
        noProject: InboxBucket?,
        reviews: InboxBucket?,
        other: InboxBucket?
    ) {
        self.all = all
        self.projects = projects
        self.noProject = noProject
        self.reviews = reviews
        self.other = other
    }

    public func bucket(id: InboxBucketID) -> InboxBucket? {
        switch id {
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
        }
    }
}
