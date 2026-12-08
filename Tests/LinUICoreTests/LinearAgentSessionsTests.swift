import Foundation
@testable import LinUICore
import Testing

/// The Linear agents tab's model (PAS-3087): client-side filters, the running
/// count and issue chip, adaptive polling, the cache and replies.
@MainActor
struct LinearAgentSessionsTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let viewer = Person(id: "me", displayName: "Pascal", avatarURL: nil)
    private static let paws = Person(id: "paws", displayName: "Paws", avatarURL: nil)

    private static func session(
        _ id: String,
        _ status: LinearAgentSessionStatus,
        issue: String = "issue-1",
        creator: Person? = viewer,
        minutesAgo: Double = 1,
        thread: String? = "thread",
        dismissed: Bool = false
    ) -> LinearAgentSession {
        LinearAgentSession(
            id: id,
            status: status,
            agent: paws,
            creator: creator,
            issue: LinearAgentSessionIssue(id: issue, identifier: "PAS-\(id)", title: "Title \(id)"),
            threadCommentID: thread,
            createdAt: now.addingTimeInterval(-3600),
            updatedAt: now.addingTimeInterval(-minutesAgo * 60),
            dismissedAt: dismissed ? now : nil
        )
    }

    // MARK: Filters and counts

    @Test func filtersRunOnTheClient() {
        let sessions = [
            Self.session("a", .complete, minutesAgo: 1),
            Self.session("b", .active, issue: "issue-2", minutesAgo: 30),
            Self.session("c", .awaitingInput, creator: Self.paws, minutesAgo: 5),
            Self.session("d", .error, issue: "issue-2", creator: nil, minutesAgo: 2),
        ]
        func ids(_ filter: LinearAgentSessionFilter, issue: String? = "issue-2") -> [String] {
            filter.apply(to: sessions, viewerID: "me", issueID: issue).map(\.id)
        }
        // Running first, then newest.
        #expect(ids(LinearAgentSessionFilter()) == ["c", "b", "a", "d"])
        #expect(ids(LinearAgentSessionFilter(scope: .mine)) == ["b", "a"])
        #expect(ids(LinearAgentSessionFilter(scope: .thisIssue)) == ["b", "d"])
        #expect(ids(LinearAgentSessionFilter(scope: .thisIssue), issue: nil).isEmpty)
        #expect(ids(LinearAgentSessionFilter(status: .running)) == ["c", "b"])
        #expect(ids(LinearAgentSessionFilter(status: .awaitingInput)) == ["c"])
        #expect(ids(LinearAgentSessionFilter(status: .finished)) == ["a", "d"])
        #expect(ids(LinearAgentSessionFilter(scope: .mine, status: .finished)) == ["a"])
        #expect(LinearAgentSessionFilter(scope: .mine).apply(to: sessions, viewerID: nil, issueID: nil)
            .isEmpty)
    }

    @Test func runningMeansActiveOrAwaitingInputAndNotDismissed() {
        let sessions = LinearAgentSessionStatus.allCases.map { Self.session($0.rawValue, $0) }
            + [Self.session("dismissed", .active, dismissed: true)]
        #expect(LinearAgentSessionList.runningCount(sessions) == 2)
        #expect(Set(sessions.filter(\.isRunning).map(\.status)) == [.active, .awaitingInput])
        #expect(LinearAgentSessionStatus.allCases.map(\.title) == [
            "Pending", "Active", "Stopping", "Awaiting input", "Complete", "Error", "Stale",
        ])
    }

    @Test func awaitingInputCountOnlyIncludesMyUndismissedWaitingSessions() {
        let sessions = [
            Self.session("mine", .awaitingInput),
            Self.session("active", .active),
            Self.session("dismissed", .awaitingInput, dismissed: true),
            Self.session("other", .awaitingInput, creator: Self.paws),
            Self.session("automation", .awaitingInput, creator: nil),
        ]
        #expect(LinearAgentSessionList.awaitingInputCount(sessions, viewerID: Self.viewer.id) == 1)
        #expect(LinearAgentSessionList.awaitingInputCount(sessions, viewerID: nil) == 0)
    }

    @Test func foregroundBadgeRefreshesWithoutAnOpenPanel() {
        let store = LinearAgentSessionsStore(fetcher: FakeAgentSessionFetcher(sessions: []), replies: nil)
        #expect(store.nextDelay(after: nil) == .seconds(300))
        store.setAppActive(true)
        #expect(store.nextDelay(after: nil) == .seconds(20))
        let limited = RateLimitedError(retryAfter: 120, snapshot: nil)
        #expect(store.nextDelay(after: limited) == .seconds(120))
        store.setAppActive(false)
        #expect(store.nextDelay(after: nil) == .seconds(300))
    }

    @Test func issueChipPrefersASessionAwaitingInput() {
        let sessions = [
            Self.session("active", .active, minutesAgo: 1),
            Self.session("asking", .awaitingInput, minutesAgo: 10),
            Self.session("done", .complete, minutesAgo: 0),
            Self.session("other", .active, issue: "issue-9"),
        ]
        #expect(LinearAgentSessionList.runningSession(forIssueID: "issue-1", in: sessions)?.id == "asking")
        #expect(LinearAgentSessionList.runningSession(forIssueID: "issue-2", in: sessions) == nil)
        #expect(LinearAgentSessionList.runningSession(forIssueID: nil, in: sessions) == nil)
    }

    @Test func pullRequestLinksComeFromExternalLinks() throws {
        var session = Self.session("a", .active)
        session.externalLinks = try [
            LinearAgentSessionLink(label: "PR", url: #require(URL(string: "https://github.com/o/r/pull/48"))),
            LinearAgentSessionLink(label: "Logs", url: #require(URL(string: "https://example.com/run/1"))),
            LinearAgentSessionLink(label: "Repo", url: #require(URL(string: "https://github.com/o/r"))),
        ]
        #expect(session.pullRequestLinks.map(\.title) == ["PR #48"])
        #expect(session.externalLinks.map(\.title) == ["PR #48", "Logs", "Repo"])
        #expect(session.headline == "Paws · PAS-a")
    }

    @Test func timelineHidesEphemeralActivitiesALaterOneReplaced() {
        func activity(_ id: String, _ seconds: Double, ephemeral: Bool) -> LinearAgentActivity {
            LinearAgentActivity(
                id: id,
                createdAt: Self.now.addingTimeInterval(seconds),
                content: .thought(id),
                ephemeral: ephemeral
            )
        }
        let detail = LinearAgentSessionDetail(session: Self.session("a", .active), activities: [
            activity("late", 3, ephemeral: true),
            activity("first", 1, ephemeral: false),
            activity("replaced", 2, ephemeral: true),
        ])
        #expect(detail.timeline.map(\.id) == ["first", "late"])
    }

    @Test func pollsFastOnlyWhileTheOverviewIsOpenAndAnAgentRuns() {
        #expect(LinearAgentSessionPolling.interval(overviewVisible: true, anyRunning: true) == .seconds(5))
        #expect(LinearAgentSessionPolling.interval(overviewVisible: true, anyRunning: false) == .seconds(20))
        #expect(LinearAgentSessionPolling.interval(overviewVisible: false, anyRunning: true) == .seconds(60))
        #expect(LinearAgentSessionPolling
            .interval(overviewVisible: false, anyRunning: false) == .seconds(300))
    }

    // MARK: Store

    @Test func refreshListsSessionsAndLoadsTheSelectedTimeline() async {
        let fetcher = FakeAgentSessionFetcher(sessions: [
            Self.session("a", .active),
            Self.session("b", .complete),
        ])
        let store = LinearAgentSessionsStore(
            fetcher: fetcher,
            replies: nil,
            clock: ManualClock(start: Self.now)
        )

        await store.refresh()
        #expect(store.sessions.map(\.id) == ["a", "b"])
        #expect(store.runningCount == 1)
        #expect(store.lastRefreshedAt == Self.now)
        #expect(await fetcher.detailRequests.isEmpty)

        store.select("b")
        await store.refresh()
        #expect(await fetcher.detailRequests == ["b"])
        #expect(store.selectedDetail?.activities.count == 1)
        #expect(store.selectedSession?.id == "b")
    }

    @Test func aFailedRefreshKeepsTheCachedListAndSaysWhy() async {
        let cache = InMemoryLinearAgentSessionCache(sessions: [Self.session("cached", .active)])
        let fetcher = FakeAgentSessionFetcher(
            sessions: [],
            failure: RateLimitedError(retryAfter: 120, snapshot: nil)
        )
        let clock = ManualClock(start: Self.now)
        let store = LinearAgentSessionsStore(fetcher: fetcher, replies: nil, cache: cache, clock: clock)

        await store.refresh()
        #expect(store.sessions.map(\.id) == ["cached"])
        #expect(store.errorMessage?.contains("rate limit") == true)
        // The backoff outlasts the open overview's fast interval.
        store.setOverviewVisible(true)
        store.stop()
        #expect(store.nextDelay(after: RateLimitedError(retryAfter: 120, snapshot: nil)) == .seconds(120))
        #expect(store.nextDelay(after: nil) == .seconds(5))

        await fetcher.setFailure(nil)
        await fetcher.setSessions([Self.session("fresh", .complete, minutesAgo: 0)])
        await store.refresh()
        #expect(await fetcher.listRequests == 1)
        clock.advance(by: 120)
        await store.refresh()
        #expect(store.errorMessage == nil)
        #expect(store.sessions.map(\.id) == ["fresh"])
        #expect(await cache.load()?.map(\.id) == ["fresh", "cached"])
    }

    @Test func fileCacheKeepsTheListAcrossLaunches() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-sessions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("workspace.json")
        var session = Self.session("a", .awaitingInput)
        session.plan = [LinearAgentPlanStep(content: "Fix", status: .inProgress)]

        await FileLinearAgentSessionCache(url: url).save([session])
        let restored = await FileLinearAgentSessionCache(url: url).load()
        #expect(restored == [session])

        let standard = FileLinearAgentSessionCache.standard(
            workspaceID: "org/../x",
            bundleIdentifier: "test.linui"
        )
        #expect(standard?.url.lastPathComponent == "orgx.json")
        #expect(standard?.url.deletingLastPathComponent().lastPathComponent == "AgentSessions")
    }

    @Test func refreshingASelectedSessionOutsideTheOverviewKeepsEveryListedSession() async {
        let sessions = (1 ... 60).map { Self.session("session-\($0)", .complete) }
        let selected = Self.session("selected", .active, minutesAgo: 0)
        let fetcher = FakeAgentSessionFetcher(sessions: sessions)
        let store = LinearAgentSessionsStore(fetcher: fetcher, replies: nil, loadsOverview: true)
        await store.refresh()
        await fetcher.setSessions(sessions + [selected])

        store.select(selected.id)
        await store.refreshDetail(id: selected.id)

        #expect(store.selectedSession == selected)
        #expect(store.selectedDetail?.activities.count == 1)
        #expect(store.sessions.count == 61)
    }

    @Test func replyPostsACommentInTheSessionThread() async {
        let fetcher = FakeAgentSessionFetcher(sessions: [Self.session("a", .awaitingInput)])
        let replies = FakeCommentCreator()
        let store = LinearAgentSessionsStore(fetcher: fetcher, replies: replies)
        await store.refresh()

        #expect(await store.sendReply("  Login keychain only.  ", to: "a"))
        let sent = await replies.requests
        #expect(sent.count == 1)
        #expect(sent.first?.issueID == "issue-1")
        #expect(sent.first?.parentID == "thread")
        #expect(sent.first?.body == "Login keychain only.")
        #expect(store.replyStatus == .idle)
        // The timeline reloads so the prompt Linear creates shows up.
        #expect(await fetcher.detailRequests == ["a"])

        #expect(await !store.sendReply("   ", to: "a"))
        #expect(await replies.requests.count == 1)
    }

    @Test func replyIsOffWithoutAThreadAndReportsFailures() async {
        let fetcher = FakeAgentSessionFetcher(sessions: [
            Self.session("threadless", .active, thread: nil),
            Self.session("a", .active),
        ])
        let replies = FakeCommentCreator(failures: [URLError(.notConnectedToInternet)])
        let store = LinearAgentSessionsStore(fetcher: fetcher, replies: replies)
        await store.refresh()

        let threadless = store.sessions.first { $0.id == "threadless" }
        #expect(threadless.flatMap(store.replyUnavailableReason(for:)) != nil)
        #expect(await !store.sendReply("Hi", to: "threadless"))
        #expect(await replies.requests.isEmpty)

        #expect(await !store.sendReply("Hi", to: "a"))
        guard case .failed = store.replyStatus else {
            Issue.record("Expected a failed reply, got \(store.replyStatus)")
            return
        }
        let readOnly = LinearAgentSessionsStore(fetcher: fetcher, replies: nil)
        #expect(readOnly.replyUnavailableReason(for: Self.session("a", .active)) != nil)
    }

    @Test func openingTheOverviewRefreshesAtOnceAndPollsOnTheClock() async throws {
        let clock = ManualClock(start: Self.now)
        let fetcher = FakeAgentSessionFetcher(sessions: [Self.session("a", .active)])
        let store = LinearAgentSessionsStore(fetcher: fetcher, replies: nil, clock: clock)
        defer { store.stop() }

        store.setOverviewVisible(true)
        try await waitForPoll(on: clock, phase: "opening the overview")
        #expect(await fetcher.listRequests == 1)
        #expect(clock.pendingDeadlines == [Self.now.addingTimeInterval(5)])

        clock.advance(by: 5)
        try await waitForPoll(on: clock, phase: "polling the open overview")
        #expect(await fetcher.listRequests == 2)
        #expect(clock.pendingDeadlines == [Self.now.addingTimeInterval(10)])

        store.setOverviewVisible(false)
        try await waitForPoll(on: clock, phase: "closing the overview")
        #expect(await fetcher.listRequests == 3)
        #expect(clock.pendingDeadlines == [Self.now.addingTimeInterval(65)])
    }

    @Test func sampleSessionsServeOffline() async throws {
        let sample = SampleLinearAgentSessions()
        let sessions = try await sample.fetchSessions(limit: 10)
        #expect(sessions.count == 5)
        #expect(LinearAgentSessionList.runningCount(sessions) == 2)
        let first = try #require(sessions.first)
        let detail = try await sample.fetchSession(id: first.id)
        #expect(!detail.timeline.isEmpty)
        await #expect(throws: SampleLinearAgentSessions.NotFound.self) {
            try await sample.fetchSession(id: "missing")
        }
    }

    private func waitForPoll(on clock: ManualClock, phase: String) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while clock.pendingDeadlines.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!clock.pendingDeadlines.isEmpty, "Poll did not park after \(phase)")
    }
}

actor FakeAgentSessionFetcher: LinearAgentSessionFetching {
    private var sessions: [LinearAgentSession]
    private var failure: (any Error)?
    private(set) var listRequests = 0
    private(set) var detailRequests: [String] = []

    init(sessions: [LinearAgentSession], failure: (any Error)? = nil) {
        self.sessions = sessions
        self.failure = failure
    }

    func setSessions(_ sessions: [LinearAgentSession]) {
        self.sessions = sessions
    }

    func setFailure(_ failure: (any Error)?) {
        self.failure = failure
    }

    func fetchSessions(limit: Int) async throws -> [LinearAgentSession] {
        listRequests += 1
        if let failure {
            throw failure
        }
        return Array(sessions.prefix(limit))
    }

    func fetchSession(id: String) async throws -> LinearAgentSessionDetail {
        detailRequests.append(id)
        if let failure {
            throw failure
        }
        guard let session = sessions.first(where: { $0.id == id }) else {
            throw URLError(.fileDoesNotExist)
        }
        let activity = LinearAgentActivity(
            id: "\(id)-1",
            createdAt: session.updatedAt,
            content: .response("Done")
        )
        return LinearAgentSessionDetail(session: session, activities: [activity])
    }
}
