import Foundation

public enum HomeSection: Int, CaseIterable, Sendable {
    case needsYou, inFlight, mergeQueue, queued, recentlyMerged

    public var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .inFlight: "In flight"
        case .mergeQueue: "Merge queue"
        case .queued: "Queued"
        case .recentlyMerged: "Recently merged"
        }
    }

    public var symbol: String {
        switch self {
        case .needsYou: "exclamationmark.circle"
        case .inFlight: "bolt.circle"
        case .mergeQueue: "arrow.triangle.pull"
        case .queued: "clock"
        case .recentlyMerged: "checkmark.circle"
        }
    }
}

public struct HomeIssue: Sendable {
    public var issue: LinkedIssue
    public var team: InboxRuleReference?
    public var updatedAt: Date
    public var state: String
    public var isOwned: Bool
    public var isQueued: Bool
    public var blockers: [String]
    public var pullRequests: [PullRequestKey]

    public init(
        issue: LinkedIssue, team: InboxRuleReference? = nil, updatedAt: Date,
        state: String, isOwned: Bool = true, isQueued: Bool, blockers: [String] = [],
        pullRequests: [PullRequestKey] = []
    ) {
        self.issue = issue
        self.team = team
        self.updatedAt = updatedAt
        self.state = state
        self.isOwned = isOwned
        self.isQueued = isQueued
        self.blockers = blockers
        self.pullRequests = pullRequests
    }
}

public struct HomePullRequest: Sendable {
    public enum State: Equatable, Sendable {
        case waiting(String), changesRequested, merged(Date)
    }

    public var row: ReviewRow
    public var state: State

    public init(row: ReviewRow, state: State) {
        self.row = row
        self.state = state
    }
}

public enum HomeDestination: Equatable, Sendable {
    case issue(LinkedIssue)
    case agent(LinkedIssue, sessionID: String)
    case review(LinkedIssue?, ReviewRow)
}

public struct HomeRow: Identifiable, Sendable {
    public var issue: LinkedIssue?
    public var team: InboxRuleReference?
    public var section: HomeSection
    public var status: String
    public var updatedAt: Date
    public var sessionID: String?
    public var review: ReviewRow?

    public var id: String {
        issue?.id ?? identifier
    }

    public var identifier: String {
        issue?.identifier ?? review?.pullRequest.key.id ?? ""
    }

    public var title: String {
        issue?.title ?? review?.pullRequest.title ?? ""
    }

    public var destination: HomeDestination? {
        if let issue {
            return .issue(issue)
        }
        return review.map { .review(nil, $0) }
    }

    public var action: HomeDestination? {
        guard section == .needsYou else { return nil }
        if let issue, let sessionID {
            return .agent(issue, sessionID: sessionID)
        }
        return review.map { .review(issue, $0) }
    }
}

public enum HomeBoard {
    public static let mergeWindow: TimeInterval = 48 * 60 * 60
    public static let noProject = "no-project"
    public static let noTeam = "no-team"

    public static func rows(
        issues: [HomeIssue], sessions: [LinearAgentSession],
        details: [String: LinearAgentSessionDetail], pullRequests: [HomePullRequest],
        now: Date
    ) -> [HomeRow] {
        let issueByID = Dictionary(issues.map { ($0.issue.id, $0) }, uniquingKeysWith: { first, _ in first })
        let eligibleSessions = sessions.filter { $0.dismissedAt == nil && $0.issue != nil }
        let byIssue = Dictionary(grouping: eligibleSessions, by: { $0.issue?.id })
        var rows: [HomeRow] = issues.compactMap(issueRow)
        for group in byIssue.values {
            let sorted = group.sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
            let needsInput = sorted.filter { $0.status == .awaitingInput || $0.status == .error }
            let active = sorted.filter { $0.status == .active }
            guard let session = IssueAgentSessions.selected(
                      from: needsInput.isEmpty ? active : needsInput,
                      preferredID: nil
                  ),
                  let info = session.issue else { continue }
            let issue = issueByID[info.id]
            rows.append(HomeRow(
                issue: issue?.issue ?? LinkedIssue(
                    id: info.id,
                    identifier: info.identifier,
                    title: info.title,
                    url: info.url
                ),
                team: issue?.team, section: needsInput.isEmpty ? .inFlight : .needsYou,
                status: sessionStatus(session, detail: details[session.id]), updatedAt: session.updatedAt,
                sessionID: session.id
            ))
        }

        for pullRequest in pullRequests {
            let linked = pullRequest.row.primaryIssue
            let issue = linked.flatMap { issueByID[$0.id] }
            if let row = pullRequestRow(pullRequest, issue: issue, now: now) {
                rows.append(row)
            }
        }

        let sorted = rows.sorted {
            if $0.section != $1.section {
                return $0.section.rawValue < $1.section.rawValue
            }
            if ($0.sessionID != nil) != ($1.sessionID != nil) {
                return $0.sessionID != nil
            }
            return ($0.updatedAt, $0.id, $0.review?.id ?? "") > ($1.updatedAt, $1.id, $1.review?.id ?? "")
        }
        var seen = Set<String>()
        return sorted.filter { seen.insert($0.id).inserted }
    }

    public static func filter(
        _ rows: [HomeRow], projects: Set<String>, teams: Set<String>, hiddenProjects: Set<String> = []
    ) -> [HomeRow] {
        rows.filter { row in
            let project = row.issue?.projectID ?? noProject
            let team = row.team?.id ?? noTeam
            return !hiddenProjects.contains(project)
                && (projects.isEmpty || projects.contains(project))
                && (teams.isEmpty || teams.contains(team))
        }
    }

    private static func issueRow(_ issue: HomeIssue) -> HomeRow? {
        guard issue.isOwned, issue.isQueued || !issue.blockers.isEmpty else { return nil }
        return HomeRow(
            issue: issue.issue, team: issue.team, section: .queued,
            status: issue.blockers.isEmpty ? issue
                .state : "Waiting: blocked by \(issue.blockers.joined(separator: ", "))",
            updatedAt: issue.updatedAt
        )
    }

    private static func pullRequestRow(_ pr: HomePullRequest, issue: HomeIssue?, now: Date) -> HomeRow? {
        let section: HomeSection
        let status: String
        switch pr.state {
        case let .merged(date):
            guard (0 ... mergeWindow).contains(now.timeIntervalSince(date)) else { return nil }
            section = .recentlyMerged
            status = "Merged"
        case .changesRequested:
            section = .needsYou
            status = "Changes requested"
        case let .waiting(message):
            section = pr.row.tab == .reviewRequested && !pr.row.pullRequest.isDraft ? .needsYou : .mergeQueue
            status = section == .needsYou ? "Waiting for your review" : message
        }
        return HomeRow(
            issue: issue?.issue ?? pr.row.primaryIssue, team: issue?.team, section: section,
            status: status, updatedAt: pr.row.pullRequest.updatedAt, review: pr.row
        )
    }

    static func sessionStatus(_ session: LinearAgentSession, detail: LinearAgentSessionDetail?) -> String {
        if session.status == .awaitingInput {
            if case let .elicitation(question) = detail?.openQuestion?.content {
                return oneLine(question)
            }
            return "Waiting for your answer"
        }
        if session.status == .error {
            if case let .error(message) = detail?.latestError?.content {
                return oneLine(message)
            }
            return "Work stopped and needs a person"
        }
        for activity in detail?.timeline.reversed() ?? [].reversed() {
            if case let .response(response) = activity.content, !oneLine(response).isEmpty {
                return oneLine(response)
            }
        }
        let status = session.plan.first { $0.status == .inProgress }?.content ?? session.summary
        return status.map(oneLine) ?? "Agent is working"
    }

    private static func oneLine(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
