import Foundation
@testable import LinUICore
import Testing

@MainActor
struct IssueAgentSessionsTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func picksNewestRunningOrAwaitingSessionAndHonorsExplicitChoice() async {
        let finished = Self.session("finished", .complete, age: 0)
        let asking = Self.session("asking", .awaitingInput, age: 10, agentID: "cursor")
        let working = Self.session("working", .active, age: 20)
        let unrelated = Self.session("other", .active, age: 0, issueID: "other")
        let store = LinearAgentSessionsStore(
            fetcher: FakeAgentSessionFetcher(sessions: [working, unrelated, asking, finished]),
            replies: nil
        )
        await store.refresh()
        let sessions = store.sessions(forIssueID: "issue")
        #expect(sessions.map(\.id) == ["finished", "asking", "working"])
        #expect(IssueAgentSessions.selected(from: sessions) == asking)
        #expect(IssueAgentSessions.selected(from: sessions, preferredID: finished.id) == finished)
        #expect(IssueAgentSessions.selected(from: [finished]) == finished)
        #expect(store.sessions(forIssueID: "unknown").isEmpty)
    }

    @Test func findsOlderSessionsWithoutExpandingTheOverlayList() async {
        let newest = (0 ..< 50).map {
            Self.session("new-\($0)", .complete, age: $0, issueID: "other")
        }
        let older = Self.session("older", .complete, age: 60)
        let fetcher = FakeAgentSessionFetcher(sessions: newest + [older])
        let cache = InMemoryLinearAgentSessionCache()
        let store = LinearAgentSessionsStore(fetcher: fetcher, replies: nil, cache: cache)
        await store.refresh()
        #expect(store.sessions(forIssueID: "issue").isEmpty)
        await store.loadHistory()
        #expect(store.sessions.count == 50)
        #expect(store.sessions(forIssueID: "issue") == [older])
        await store.loadHistory()
        #expect(await fetcher.listRequests == 2)

        await fetcher.setFailure(URLError(.notConnectedToInternet))
        let restored = LinearAgentSessionsStore(fetcher: fetcher, replies: nil, cache: cache)
        await restored.refresh()
        #expect(restored.sessions(forIssueID: "issue") == [older])
    }

    @Test func questionsAreLiftedOnlyUntilAnsweredAndParseChoices() {
        let activity = Self.activity(.elicitation("Which?\n- **Fast**\n- `Safe`"))
        let prompt = Self.activity(.prompt("Safe"), age: -1)
        let asking = Self.session("asking", .awaitingInput)
        let detail = LinearAgentSessionDetail(session: asking, activities: [activity])
        #expect(detail.openQuestion == activity)
        #expect(LinearAgentSessionDetail(session: asking, activities: [activity, prompt]).openQuestion == nil)
        #expect(IssueAgentSessions.answers(in: "Which?\n- **Fast**\n- `Safe`") == ["Fast", "Safe"])
        #expect(IssueAgentSessions.answers(in: "Would you prefer fast or safe?") == ["fast", "safe"])
        #expect(IssueAgentSessions.answers(in: "Can you describe the bug?").isEmpty)
        #expect(IssueAgentSessions.answers(in: "Fast or safe or both?").isEmpty)
    }

    @Test func staleErrorStoppingAndDismissedSessions() async {
        let stale = Self.session("stale", .stale)
        let error = Self.session("error", .error)
        let stopping = Self.session("stopping", .stopping)
        var dismissed = Self.session("dismissed", .awaitingInput)
        dismissed.dismissedAt = Self.now
        var threadless = Self.session("threadless", .awaitingInput)
        threadless.threadCommentID = nil
        let replies = FakeCommentCreator()
        let store = LinearAgentSessionsStore(
            fetcher: FakeAgentSessionFetcher(sessions: [stale, error, stopping, dismissed, threadless]),
            replies: replies
        )
        await store.refresh()

        let question = Self.activity(.elicitation("Continue?"))
        let failed = Self.activity(.error("Build failed"))
        #expect(LinearAgentSessionDetail(session: stale, activities: [question]).openQuestion == nil)
        #expect(LinearAgentSessionDetail(session: dismissed, activities: [question]).openQuestion == nil)
        #expect(LinearAgentSessionDetail(session: error, activities: [failed]).latestError == failed)
        #expect(dismissed.issueStatus == .complete)
        #expect(store.replyUnavailableReason(for: threadless)
            == "This session has no comment thread to reply in. Open it in Linear.")
        #expect(await !store.sendReply("Continue", to: threadless.id))
        #expect(await !store.sendReply("Continue", to: stopping.id))
        #expect(await store.sendReply("Wake up", to: stale.id))
        #expect(await store.sendReply("Please retry", to: error.id))
        #expect(await replies.requests.map(\.body) == ["Wake up", "Please retry"])
    }

    @Test func issuePollingChangesCadencePausesAndRestarts() async throws {
        let clock = ManualClock(start: Self.now)
        let active = Self.session("session", .active)
        let fetcher = FakeAgentSessionFetcher(sessions: [active])
        let store = LinearAgentSessionsStore(fetcher: fetcher, replies: nil, clock: clock)
        await store.refresh()
        let poll = Task { await store.pollIssueSession(id: active.id) }
        defer { poll.cancel() }
        #expect(try await clock.nextDeadline() == Self.now.addingTimeInterval(5))

        var awaiting = active
        awaiting.status = .awaitingInput
        await fetcher.setSessions([awaiting])
        clock.advance(by: 5)
        #expect(try await clock.nextDeadline() == Self.now.addingTimeInterval(25))
        clock.advance(by: 120)
        await poll.value
        #expect(clock.pendingDeadlines.isEmpty)
        #expect(await fetcher.detailRequests.count == 3)
        #expect(await fetcher.listRequests == 1)

        let refocused = Task { await store.pollIssueSession(id: active.id) }
        defer { refocused.cancel() }
        #expect(try await clock.nextDeadline() == clock.now.addingTimeInterval(20))
        refocused.cancel()
        await refocused.value
        #expect(clock.pendingDeadlines.isEmpty)
    }

    @Test func issuePollingHonorsRetryAfterAndRetainsLastDetail() async throws {
        let clock = ManualClock(start: Self.now)
        let active = Self.session("active", .active)
        let fetcher = FakeAgentSessionFetcher(sessions: [active])
        let store = LinearAgentSessionsStore(fetcher: fetcher, replies: nil, clock: clock)
        await store.refresh()
        await store.refreshDetail(id: active.id)
        let detail = store.details[active.id]
        await fetcher.setFailure(RateLimitedError(retryAfter: 90, snapshot: nil))

        let poll = Task { await store.pollIssueSession(id: active.id) }
        defer { poll.cancel() }
        #expect(try await clock.nextDeadline() == Self.now.addingTimeInterval(90))
        await store.refreshDetail(id: active.id)
        #expect(store.details[active.id] == detail)
        #expect(await fetcher.detailRequests.count == 2)
    }

    private static func session(
        _ id: String,
        _ status: LinearAgentSessionStatus,
        age: Int = 0,
        issueID: String = "issue",
        agentID: String = "paws"
    ) -> LinearAgentSession {
        let date = now.addingTimeInterval(-Double(age))
        return LinearAgentSession(
            id: id,
            status: status,
            agent: Person(id: agentID, displayName: agentID, avatarURL: nil),
            issue: LinearAgentSessionIssue(id: issueID, identifier: "PAS-1", title: "Issue"),
            threadCommentID: "thread",
            createdAt: date,
            updatedAt: date
        )
    }

    private static func activity(
        _ content: LinearAgentActivity.Content,
        age: Int = 0
    ) -> LinearAgentActivity {
        LinearAgentActivity(
            id: "activity-\(age)",
            createdAt: now.addingTimeInterval(-Double(age)),
            content: content
        )
    }
}
