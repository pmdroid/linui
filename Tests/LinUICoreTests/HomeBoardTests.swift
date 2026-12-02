import Foundation
import LinUICore
import Testing

struct HomeBoardTests {
    private let now = Date(timeIntervalSince1970: 200_000)
    private let issue = LinkedIssue(
        id: "issue",
        identifier: "DEP-974",
        title: "Ship Home",
        projectID: "project"
    )
    private let agent = Person(id: "agent", displayName: "Agent", avatarURL: nil)
    private let key = PullRequestKey(owner: "org", repo: "repo", number: 12)

    private struct Scenario {
        let issues: [HomeIssue]
        let sessions: [LinearAgentSession]
        let pullRequests: [HomePullRequest]
        let section: HomeSection

        init(
            _ issues: [HomeIssue], _ sessions: [LinearAgentSession],
            _ pullRequests: [HomePullRequest], _ section: HomeSection
        ) {
            self.issues = issues
            self.sessions = sessions
            self.pullRequests = pullRequests
            self.section = section
        }
    }

    @Test
    func sectionPriorityAndDestinations() {
        let active = session(.active)
        let waiting = session(.awaitingInput)
        let review = pullRequest(.waiting("Checking"), tab: .reviewRequested)
        let mergeQueue = pullRequest(.waiting("Checking"))
        let merged = pullRequest(.merged(now))
        let queued = HomeIssue(
            issue: issue,
            updatedAt: now,
            state: "Todo",
            isQueued: true,
            blockers: ["DEP-871"]
        )

        let cases: [Scenario] = [
            Scenario([queued], [active, waiting], [review, merged], .needsYou),
            Scenario([queued], [active], [review, merged], .needsYou),
            Scenario([queued], [active], [mergeQueue, merged], .inFlight),
            Scenario([queued], [], [mergeQueue, merged], .mergeQueue),
            Scenario([queued], [], [merged], .queued),
            Scenario([], [], [merged], .recentlyMerged),
        ]
        for scenario in cases {
            let expected = scenario.section
            let rows = HomeBoard.rows(
                issues: scenario.issues, sessions: scenario.sessions, details: [:],
                pullRequests: scenario.pullRequests, now: now
            )
            #expect(rows.map(\.section) == [expected])
            #expect(rows.first?.destination == .issue(issue))
            if scenario.sessions.contains(waiting) {
                #expect(rows.first?.action == .agent(issue, sessionID: waiting.id))
            } else if expected == .needsYou {
                #expect(rows.first?.action == .review(issue, review.row))
            } else {
                #expect(rows.first?.action == nil)
            }
            if expected == .queued {
                #expect(rows.first?.status == "Waiting: blocked by DEP-871")
            }
        }
    }

    @Test
    func latestQuestionSuppliesStatusAndSessionAge() throws {
        var waiting = session(.awaitingInput)
        waiting.updatedAt = now.addingTimeInterval(-180)
        let detail = LinearAgentSessionDetail(
            session: waiting,
            activities: [LinearAgentActivity(
                id: "question",
                createdAt: now,
                content: .elicitation("Which\nbranch?")
            )]
        )
        let row = try #require(HomeBoard.rows(
            issues: [], sessions: [waiting], details: [waiting.id: detail],
            pullRequests: [pullRequest(.changesRequested)], now: now
        ).first)
        #expect(row.status == "Which branch?")
        #expect(row.updatedAt == waiting.updatedAt)
        #expect(try row.action == .agent(#require(row.issue), sessionID: waiting.id))
    }

    @Test
    func filtersAndMergeWindow() throws {
        let queued = HomeIssue(
            issue: issue, team: InboxRuleReference(id: "team", name: "Team"), updatedAt: now,
            state: "Todo", isQueued: true
        )
        var unlinked = pullRequest(.merged(now.addingTimeInterval(-HomeBoard.mergeWindow)))
        unlinked.row.linkedIssues = []
        let rows = HomeBoard.rows(
            issues: [queued],
            sessions: [],
            details: [:],
            pullRequests: [unlinked],
            now: now
        )
        #expect(HomeBoard.filter(rows, projects: ["project"], teams: ["team"]).map(\.id) == [issue.id])
        #expect(HomeBoard.filter(rows, projects: [HomeBoard.noProject], teams: []).map(\.id) == [key.id])
        #expect(HomeBoard.filter(rows, projects: [], teams: [], hiddenProjects: ["project"])
            .map(\.id) == [key.id])

        unlinked.state = .merged(now.addingTimeInterval(-HomeBoard.mergeWindow - 1))
        #expect(HomeBoard.rows(issues: [], sessions: [], details: [:], pullRequests: [unlinked], now: now)
            .isEmpty)
        unlinked.state = .changesRequested
        let review = try #require(HomeBoard.rows(
            issues: [], sessions: [], details: [:], pullRequests: [unlinked], now: now
        ).first)
        #expect(review.action == .review(nil, unlinked.row))
    }

    private func session(_ status: LinearAgentSessionStatus) -> LinearAgentSession {
        LinearAgentSession(
            id: status.rawValue, status: status, agent: agent,
            issue: LinearAgentSessionIssue(
                id: issue.id,
                identifier: issue.identifier,
                title: issue.title,
                url: nil
            ),
            createdAt: now, updatedAt: now
        )
    }

    private func pullRequest(_ state: HomePullRequest.State, tab: ReviewTab = .authored) -> HomePullRequest {
        HomePullRequest(row: ReviewRow(
            pullRequest: ReviewPullRequest(
                key: key,
                title: "Change",
                author: agent,
                createdAt: now,
                updatedAt: now
            ),
            tab: tab, linkedIssues: [issue]
        ), state: state)
    }
}
