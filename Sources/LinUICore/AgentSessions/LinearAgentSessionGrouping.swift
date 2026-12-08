import Foundation

public enum LinearAgentSessionGrouping: String, CaseIterable, Identifiable, Sendable {
    case project
    case status
    case agent

    public var id: Self {
        self
    }

    public var title: String {
        switch self {
        case .project: "By project"
        case .status: "By status"
        case .agent: "By agent"
        }
    }

    public enum Key: Hashable, Sendable {
        case project(String?)
        case status(LinearAgentSessionStatus)
        case agent(String)
    }

    public struct Group: Identifiable, Sendable {
        public var id: Key
        public var title: String
        public var color: String?
        public var sessions: [LinearAgentSession]
    }

    public func key(for session: LinearAgentSession) -> Key {
        switch self {
        case .project: .project(session.issue?.project?.id)
        case .status: .status(session.issueStatus)
        case .agent: .agent(session.agent.id)
        }
    }

    public func groups(in sessions: [LinearAgentSession]) -> [Group] {
        Dictionary(grouping: sessions, by: key(for:)).compactMap { key, members -> Group? in
            guard let newest = members.max(by: { ($0.updatedAt, $0.id) < ($1.updatedAt, $1.id) })
            else { return nil }
            let sorted = members.sorted(by: Self.precedes)
            switch key {
            case .project:
                let project = newest.issue?.project
                return Group(
                    id: key,
                    title: project?.name ?? "No project",
                    color: project?.color,
                    sessions: sorted
                )
            case let .status(status):
                return Group(id: key, title: status.title, sessions: sorted)
            case .agent:
                return Group(id: key, title: newest.agent.displayName, sessions: sorted)
            }
        }.sorted(by: Self.groupPrecedes)
    }

    private static func precedes(_ lhs: LinearAgentSession, _ rhs: LinearAgentSession) -> Bool {
        let left = priority(lhs.issueStatus)
        let right = priority(rhs.issueStatus)
        if left != right {
            return left < right
        }
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        return lhs.id < rhs.id
    }

    private static func priority(_ status: LinearAgentSessionStatus) -> Int {
        switch status {
        case .awaitingInput: 0
        case .active: 1
        default: 2
        }
    }

    private static func groupPrecedes(_ lhs: Group, _ rhs: Group) -> Bool {
        if case .project(nil) = lhs.id {
            return false
        }
        if case .project(nil) = rhs.id {
            return true
        }
        if case let .status(left) = lhs.id, case let .status(right) = rhs.id,
           priority(left) != priority(right)
        {
            return priority(left) < priority(right)
        }
        let order = lhs.title.localizedStandardCompare(rhs.title)
        if order != .orderedSame {
            return order == .orderedAscending
        }
        return (lhs.sessions.first?.id ?? "") < (rhs.sessions.first?.id ?? "")
    }
}

public enum LinearAgentSessionView: String, CaseIterable, Identifiable, Sendable {
    case all
    case needsMe
    case running
    case failed
    case finishedToday

    public var id: Self {
        self
    }

    public var title: String {
        switch self {
        case .all: "All sessions"
        case .needsMe: "Needs me"
        case .running: "Running"
        case .failed: "Failed"
        case .finishedToday: "Finished today"
        }
    }

    public func matches(_ session: LinearAgentSession, today: Date, calendar: Calendar = .current) -> Bool {
        switch self {
        case .all: true
        case .needsMe: session.issueStatus == .awaitingInput
        case .running: session.issueStatus == .active
        case .failed: session.issueStatus == .error
        case .finishedToday:
            session.issueStatus.isFinished
                && calendar.isDate(
                    session.dismissedAt ?? session.endedAt ?? session.updatedAt,
                    inSameDayAs: today
                )
        }
    }

    public static func matchesSearch(_ session: LinearAgentSession, query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            return true
        }
        guard let issue = session.issue else { return false }
        return issue.identifier.localizedStandardContains(query) || issue.title
            .localizedStandardContains(query)
    }
}
