import Foundation

public struct IssueLabel: Equatable, Sendable, Hashable, Identifiable, Codable {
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

public struct IssueComment: Equatable, Sendable, Identifiable, Codable {
    public var id: String
    public var body: String
    public var createdAt: Date
    public var editedAt: Date?
    public var url: URL?
    public var parentID: String?
    public var agentSessionID: String?
    public var author: Person
    public var resolvedAt: Date?
    public var resolvedBy: Person?

    public init(
        id: String,
        body: String,
        createdAt: Date,
        url: URL?,
        parentID: String?,
        author: Person,
        editedAt: Date? = nil,
        resolvedAt: Date? = nil,
        resolvedBy: Person? = nil,
        agentSessionID: String? = nil
    ) {
        self.id = id
        self.body = body
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.url = url
        self.parentID = parentID
        self.agentSessionID = agentSessionID
        self.author = author
        self.resolvedAt = resolvedAt
        self.resolvedBy = resolvedBy
    }

    public var isResolved: Bool {
        resolvedAt != nil
    }
}

public struct IssueCycle: Equatable, Sendable, Codable {
    public var id: String
    public var number: Int
    public var name: String?
    public var startsAt: Date?
    public var endsAt: Date?

    public init(id: String, number: Int, name: String?, startsAt: Date?, endsAt: Date?) {
        self.id = id
        self.number = number
        self.name = name
        self.startsAt = startsAt
        self.endsAt = endsAt
    }

    /// Linear shows a cycle's custom name when it has one, otherwise "Cycle N".
    public var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            return name
        }
        return "Cycle \(number)"
    }
}

/// The issue on the other side of a relation, with enough to render a row.
public struct RelatedIssue: Equatable, Sendable, Codable {
    public var id: String
    public var identifier: String
    public var title: String
    public var url: URL?
    public var stateName: String
    public var stateType: String
    public var stateColor: String

    public init(
        id: String,
        identifier: String,
        title: String,
        url: URL?,
        stateName: String,
        stateType: String,
        stateColor: String
    ) {
        self.id = id
        self.identifier = identifier
        self.title = title
        self.url = url
        self.stateName = stateName
        self.stateType = stateType
        self.stateColor = stateColor
    }
}

/// One row from `relations` (outgoing) or `inverseRelations` (inverse).
///
/// Linear stores a relation once, on the issue that created it. `blocks` read
/// from the other side means "blocked by", and `duplicate` means "duplicated by".
public struct IssueRelation: Equatable, Sendable, Identifiable, Codable {
    public enum Direction: Equatable, Sendable, Codable {
        case outgoing
        case inverse
    }

    public var id: String
    public var type: String
    public var direction: Direction
    public var issue: RelatedIssue

    public init(id: String, type: String, direction: Direction, issue: RelatedIssue) {
        self.id = id
        self.type = type
        self.direction = direction
        self.issue = issue
    }

    public var label: String {
        switch (type, direction) {
        case ("blocks", .outgoing):
            "Blocks"
        case ("blocks", .inverse):
            "Blocked by"
        case ("duplicate", .outgoing):
            "Duplicate of"
        case ("duplicate", .inverse):
            "Duplicated by"
        case ("related", _):
            "Related"
        case ("similar", _):
            "Similar"
        default:
            type
        }
    }

    /// Blocking relations first, then duplicates, then the rest.
    public var sortRank: Int {
        switch (type, direction) {
        case ("blocks", .inverse):
            0
        case ("blocks", .outgoing):
            1
        case ("duplicate", _):
            2
        case ("related", _):
            3
        default:
            4
        }
    }
}

public struct IssueDetail: Equatable, Sendable, Identifiable, Codable {
    public var id: String
    public var identifier: String
    public var title: String
    public var url: URL
    public var descriptionText: String
    /// Linear's 0–4 scale: 0 none, 1 urgent, 2 high, 3 medium, 4 low.
    public var priority: Int
    public var priorityLabel: String?
    public var dueDate: String?
    public var stateName: String
    public var stateType: String
    public var stateColor: String
    public var assignee: Person?
    public var delegate: Person?
    public var hasDelegationHistory: Bool?
    public var labels: [IssueLabel]
    public var projectName: String?
    public var cycle: IssueCycle?
    public var branchName: String
    public var teamKey: String
    public var updatedAt: Date?
    public var comments: [IssueComment]
    public var relations: [IssueRelation]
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
        priority: Int = 0,
        cycle: IssueCycle? = nil,
        branchName: String = "",
        updatedAt: Date? = nil,
        relations: [IssueRelation] = [],
        attachments: [IssueAttachment] = [],
        delegate: Person? = nil
    ) {
        self.id = id
        self.identifier = identifier
        self.title = title
        self.url = url
        self.descriptionText = descriptionText
        self.priority = priority
        self.priorityLabel = priorityLabel
        self.dueDate = dueDate
        self.stateName = stateName
        self.stateType = stateType
        self.stateColor = stateColor
        self.assignee = assignee
        self.delegate = delegate
        self.labels = labels
        self.projectName = projectName
        self.cycle = cycle
        self.branchName = branchName
        self.teamKey = teamKey
        self.updatedAt = updatedAt
        self.comments = comments
        self.relations = relations
        self.attachments = attachments
    }

    /// Top-level comments with their replies, oldest thread first.
    public var commentThreads: [CommentThread] {
        CommentThreading.threads(comments)
    }

    /// GitHub pull requests linked through attachments, in attachment order.
    public var linkedPullRequests: [LinkedPullRequest] {
        attachments.compactMap(\.pullRequest)
    }

    /// Attachments that are not shown as pull request cards.
    public var otherAttachments: [IssueAttachment] {
        attachments.filter { $0.pullRequest == nil }
    }

    public var sortedRelations: [IssueRelation] {
        relations.sorted { lhs, rhs in
            if lhs.sortRank != rhs.sortRank {
                return lhs.sortRank < rhs.sortRank
            }
            return lhs.issue.identifier.localizedStandardCompare(rhs.issue.identifier) == .orderedAscending
        }
    }

    public func comment(id: String) -> IssueComment? {
        comments.first { $0.id == id }
    }
}
