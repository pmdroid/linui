import Foundation
import LinUICore
import Testing

struct LinearAgentSessionGroupingTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let atlas = LinearAgentSessionProject(id: "atlas", name: "Atlas", color: "#5E6AD2")
    private static let agent = Person(id: "paws", displayName: "Paws", avatarURL: nil)

    @Test func groupsProjectsByIDAndPutsUnassignedSessionsLast() {
        var renamed = Self.make("renamed", .active, age: 50)
        renamed.issue?.project?.name = "Former name"
        var sameName = Self.make("other", .active, age: 1)
        sameName.issue?.project?.id = "other-project"
        var noProject = Self.make("unassigned", .pending, age: 1)
        noProject.issue?.project = nil
        var noIssue = Self.make("no-issue", .pending, age: 2)
        noIssue.issue = nil

        let groups = LinearAgentSessionGrouping.project.groups(in: [
            renamed, sameName, noProject, noIssue, Self.make("latest", .active, age: 2),
        ])

        #expect(groups.map(\.title) == ["Atlas", "Atlas", "No project"])
        let atlas = groups.first { $0.id == .project("atlas") }
        #expect(atlas?.color == "#5E6AD2")
        #expect(atlas?.sessions.map(\.id) == ["latest", "renamed"])
        #expect(groups.last?.id == .project(nil))
        #expect(groups.last?.sessions.map(\.id) == ["unassigned", "no-issue"])
    }

    @Test func ordersAwaitingInputThenActiveThenOtherSessionsByMostRecentUpdate() {
        var dismissed = Self.make("dismissed", .awaitingInput, age: 3)
        dismissed.dismissedAt = Self.now
        let sessions = [
            Self.make("error", .error, age: 2),
            Self.make("active-old", .active, age: 5),
            Self.make("newer-question", .awaitingInput, age: 60),
            Self.make("complete", .complete, age: 1),
            Self.make("active-new", .active, age: 4),
            Self.make("older-question", .awaitingInput, age: 70),
            Self.make("another-complete", .complete, age: 1),
            dismissed,
        ]
        let expected = [
            "newer-question", "older-question", "active-new", "active-old",
            "another-complete", "complete", "error", "dismissed",
        ]

        for grouping in [LinearAgentSessionGrouping.project, .agent] {
            #expect(grouping.groups(in: sessions).first?.sessions.map(\.id) == expected)
        }
    }

    @Test func groupsByEffectiveStatusAndAgentID() {
        let question = Self.make("question", .awaitingInput, age: 2)
        var active = Self.make("active", .active, age: 1)
        active.agent.id = "different-agent-with-same-name"
        var dismissed = Self.make("dismissed", .active, age: 3)
        dismissed.dismissedAt = Self.now
        let sessions = [active, dismissed, question]

        let status = LinearAgentSessionGrouping.status.groups(in: sessions)
        #expect(status.map(\.id) == [.status(.awaitingInput), .status(.active), .status(.complete)])
        #expect(status.map { $0.sessions.map(\.id) } == [["question"], ["active"], ["dismissed"]])
        let agent = LinearAgentSessionGrouping.agent.groups(in: sessions)
        #expect(agent.map(\.id) == [.agent("different-agent-with-same-name"), .agent("paws")])
        #expect(agent.map { $0.sessions.map(\.id) } == [["active"], ["question", "dismissed"]])
    }

    @Test func searchesIssueOnlyAndCountsTodaysCompletionsUsingTheCalendar() {
        let calendar = Calendar(identifier: .gregorian)
        let midnight = calendar.startOfDay(for: Self.now)
        let today = midnight.addingTimeInterval(60)
        let question = Self.make("question", .awaitingInput, age: 200)
        var complete = Self.make("complete", .complete, age: 1)
        complete.endedAt = midnight.addingTimeInterval(-1)
        var failed = Self.make("failed", .error, age: 2)
        failed.endedAt = midnight

        #expect(LinearAgentSessionView.matchesSearch(question, query: " arc-42 "))
        #expect(LinearAgentSessionView.matchesSearch(question, query: "Resume sync"))
        #expect(!LinearAgentSessionView.matchesSearch(question, query: "Paws"))
        #expect(LinearAgentSessionView.needsMe.matches(question, today: today))
        #expect(!LinearAgentSessionView.running.matches(question, today: today))
        #expect(!LinearAgentSessionView.finishedToday.matches(complete, today: today, calendar: calendar))
        #expect(LinearAgentSessionView.finishedToday.matches(failed, today: today, calendar: calendar))
    }

    private static func make(
        _ id: String,
        _ status: LinearAgentSessionStatus,
        age: TimeInterval
    ) -> LinearAgentSession {
        LinearAgentSession(
            id: id,
            status: status,
            agent: agent,
            issue: LinearAgentSessionIssue(
                id: "issue",
                identifier: "ARC-42",
                title: "Résumé sync",
                project: atlas
            ),
            createdAt: now.addingTimeInterval(-3600),
            updatedAt: now.addingTimeInterval(-age)
        )
    }
}
