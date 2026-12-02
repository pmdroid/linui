import Foundation

public enum InboxGrouping: String, CaseIterable, Sendable {
    case none, priority, project, type

    public var title: String {
        rawValue.capitalized
    }

    public static func preferenceKey(workspaceID: String) -> String {
        "inbox.grouping.\(workspaceID)"
    }

    public static func expansionKey(workspaceID: String) -> String {
        "inbox.grouping.collapsed.\(workspaceID)"
    }

    public func key(for item: InboxItem, linkedIssue: LinkedIssue? = nil) -> InboxSectionKey {
        switch self {
        case .none:
            .flat
        case .priority:
            (item.category == .pullRequest || item.kind == .reviewRequested || item.kind == .pullRequest)
                && item.issueID == nil && linkedIssue == nil && item.priority == nil
                ? .pullRequests
                : .issuePriority(Self.normalized(item.priority ?? linkedIssue?.priority))
        case .project:
            .project(item.projectID ?? linkedIssue?.projectID ?? "")
        case .type:
            .type(AlertCategory.classify(item))
        }
    }

    public func key(for row: ReviewRow) -> InboxSectionKey {
        switch self {
        case .none: .flat
        case .priority:
            row.primaryIssue.map { .issuePriority(Self.normalized($0.priority)) } ?? .pullRequests
        case .project: .project(row.primaryIssue?.projectID ?? "")
        case .type: .type(.reviews)
        }
    }

    private static func normalized(_ value: Int?) -> Int {
        guard let value, (1 ... 4).contains(value) else {
            return 0
        }
        return value
    }

    public func sections<Row: Identifiable>(
        _ rows: [Row],
        key: (Row) -> InboxSectionKey,
        unread: (Row) -> Bool,
        date: (Row) -> Date
    ) -> [InboxSection<Row>] where Row.ID == String {
        guard !rows.isEmpty else {
            return []
        }
        guard self != .none else {
            return [InboxSection(id: .flat, rows: rows)]
        }
        let sorted = rows.sorted { left, right in
            if unread(left) != unread(right) {
                return unread(left)
            }
            if date(left) != date(right) {
                return date(left) > date(right)
            }
            return left.id < right.id
        }
        let groups = Dictionary(grouping: sorted, by: key)
        var seen = Set<InboxSectionKey>()
        let keys = sorted.map(key).filter { seen.insert($0).inserted }
        return keys.sorted { $0.rank < $1.rank }.compactMap { key in
            groups[key].map { InboxSection(id: key, rows: $0) }
        }
    }

    public func sections(
        _ items: [InboxItem],
        linkedIssues: [PullRequestKey: LinkedIssue] = [:]
    ) -> [InboxSection<InboxItem>] {
        sections(items, key: { item in
            key(for: item, linkedIssue: item.linkedIssue(in: linkedIssues))
        }, unread: \.isUnread, date: \.createdAt)
    }
}

public enum InboxSectionKey: Hashable, Sendable {
    case flat
    case issuePriority(Int)
    case pullRequests
    case project(String)
    case type(AlertCategory)

    var rank: Int {
        switch self {
        case .flat: 0
        case let .issuePriority(priority): priority == 0 ? 5 : priority
        case .pullRequests: 6
        case let .project(id): id.isEmpty ? 1 : 0
        case let .type(category): AlertCategory.allCases.firstIndex(of: category) ?? 0
        }
    }

    public var preferenceID: String {
        switch self {
        case .flat: "none"
        case let .issuePriority(priority): "priority.\(priority)"
        case .pullRequests: "priority.pullRequests"
        case let .project(id): "project.\(id)"
        case let .type(category): "type.\(category.rawValue)"
        }
    }

    public var title: String {
        switch self {
        case .flat: ""
        case .issuePriority(1): "Urgent"
        case .issuePriority(2): "High"
        case .issuePriority(3): "Medium"
        case .issuePriority(4): "Low"
        case .issuePriority: "No priority"
        case .pullRequests: "Pull requests"
        case let .project(id): id.isEmpty ? "No project" : "Project"
        case let .type(category): category.title
        }
    }
}

public struct InboxSection<Row>: Identifiable {
    public var id: InboxSectionKey
    public var rows: [Row]
}

public extension InboxItem {
    func linkedIssue(in issues: [PullRequestKey: LinkedIssue]) -> LinkedIssue? {
        guard isPullRequestActivity, let url, let key = PullRequestKey(url: url) else {
            return nil
        }
        return issues[key]
    }
}

public extension ReviewQueue {
    var linkedIssuesByPullRequest: [PullRequestKey: LinkedIssue] {
        var issues: [PullRequestKey: LinkedIssue] = [:]
        for row in reviewRequested + authored {
            issues[row.pullRequest.key] = row.primaryIssue
        }
        return issues
    }
}
