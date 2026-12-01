import Foundation

/// The choices the rule editor offers, gathered from the rows in the inbox
/// and from what the rule being edited already names.
public struct InboxRuleCatalog: Equatable, Sendable {
    /// Linear `type` strings: the ones LinUI knows plus any seen in the inbox.
    public var notificationTypes: [String]
    public var projects: [InboxRuleReference]
    public var teams: [InboxRuleReference]
    public var actors: [InboxRuleReference]
    public var labels: [String]

    public init(items: [InboxItem], including rule: InboxRule? = nil) {
        let conditions = rule?.conditions ?? InboxRuleConditions()
        notificationTypes = Self.sortedUnique(
            Array(NotificationEvent.known.keys) + items.map(\.type) + conditions.notificationTypes
        )
        projects = Self.references(
            items.compactMap { item in
                item.projectID.map { InboxRuleReference(id: $0, name: item.projectName ?? $0) }
            } + conditions.projects
        )
        teams = Self.references(
            items.compactMap { item in
                item.teamID.map { InboxRuleReference(id: $0, name: item.teamName ?? item.teamKey ?? $0) }
            } + conditions.teams
        )
        actors = Self.references(
            items.map { InboxRuleReference(id: $0.actor.id, name: $0.actor.displayName) } + conditions.actors
        )
        labels = Self.sortedUnique(items.flatMap { $0.issueLabels?.map(\.name) ?? [] } + conditions.labels)
    }

    /// The first name seen for each id, sorted by name.
    private static func references(_ values: [InboxRuleReference]) -> [InboxRuleReference] {
        var seen = Set<String>()
        let unique = values.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        return unique.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    /// Case-insensitively unique, first spelling kept, sorted.
    private static func sortedUnique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

public extension InboxRuleConditions {
    /// One line for the rule list, such as
    /// "Status changed · from Maya Chen · in Atlas Sync".
    var summary: String {
        var parts: [String] = []
        if !notificationTypes.isEmpty {
            parts.append(Self.list(notificationTypes))
        }
        if !kinds.isEmpty {
            parts.append(Self.list(kinds.map(\.title)))
        }
        if let reviewRoute {
            parts.append(reviewRoute.title.lowercased())
        }
        if !actors.isEmpty {
            parts.append("from " + Self.list(actors.map(\.name)))
        }
        if botActorsOnly {
            parts.append("from bots")
        }
        if !projects.isEmpty {
            parts.append("in " + Self.list(projects.map(\.name)))
        }
        if !teams.isEmpty {
            parts.append("team " + Self.list(teams.map(\.name)))
        }
        if !labels.isEmpty {
            parts.append("labeled " + Self.list(labels))
        }
        return parts.isEmpty ? "No conditions, matches nothing" : parts.joined(separator: " · ")
    }

    private static func list(_ values: [String]) -> String {
        values.count <= 2 ? values.joined(separator: " or ") : "\(values[0]) or \(values.count - 1) more"
    }
}

public extension NotificationKind {
    /// A short noun phrase for the rule editor, such as "Review requests".
    var title: String {
        switch self {
        case .mention: "Mentions"
        case .comment: "Comments"
        case .reply: "Replies"
        case .reaction: "Reactions"
        case .assigned: "Assignments"
        case .unassigned: "Unassignments"
        case .created: "New issues"
        case .edited: "Edits"
        case .statusChanged: "Status changes"
        case .priority: "Priority changes"
        case .due: "Due dates"
        case .blocked: "Blockers"
        case .unblocked: "Unblocked issues"
        case .subscribed: "Subscriptions"
        case .reminder: "Reminders"
        case .triage: "Triage"
        case .resolved: "Resolved threads"
        case .sla: "SLA updates"
        case .reviewRequested: "Review requests"
        case .pullRequest: "Pull request updates"
        case .projectUpdate: "Project updates"
        case .project: "Project changes"
        case .document: "Documents"
        case .initiative: "Initiatives"
        case .customer: "Customer requests"
        case .system: "System messages"
        case .unknown: "Other notifications"
        }
    }
}
