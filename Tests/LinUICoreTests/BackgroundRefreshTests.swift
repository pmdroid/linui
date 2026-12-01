import Foundation
import LinUICore
import Testing

struct BackgroundRefreshTests {
    @Test func pollNowPollsAtOnceAndPlansTheNextPollFromIt() async throws {
        let clock = ManualClock()
        let start = clock.now
        let fetcher = ScriptedFetcher(clock: clock, steps: [
            .items([pollItem("a")], nil),
            .items([pollItem("a"), pollItem("b")], nil),
        ])
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()
        #expect(try await clock.nextDeadline() == start.addingTimeInterval(60))

        clock.advance(by: 30)
        let event = await scheduler.pollNow()

        guard case let .synced(sync) = event else {
            Issue.record("Expected a synced event, got \(String(describing: event))")
            return
        }
        #expect(sync.syncedAt == start.addingTimeInterval(30))
        #expect(sync.diff.newUnread.map(\.id) == ["b"])
        #expect(await fetcher.requestTimes == [start, start.addingTimeInterval(30)])
        // The timed poll moves to a full interval after the background poll.
        #expect(await scheduler.nextPollAt == start.addingTimeInterval(90))
        #expect(try await clock.nextDeadline() == start.addingTimeInterval(90))
        #expect(clock.pendingDeadlines.count == 1)
        await scheduler.stop()
    }

    @Test func pollNowSendsNothingInsideARateLimitBackoff() async throws {
        let clock = ManualClock()
        let start = clock.now
        let fetcher = ScriptedFetcher(clock: clock, steps: [
            .rateLimited(RateLimitedError(retryAfter: 120, snapshot: nil)),
        ])
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()
        #expect(try await clock.nextDeadline() == start.addingTimeInterval(120))

        clock.advance(by: 60)
        #expect(await scheduler.pollNow() == nil)
        #expect(await scheduler.blockedUntil == start.addingTimeInterval(120))
        #expect(await fetcher.requestCount == 1)
        #expect(clock.pendingDeadlines == [start.addingTimeInterval(120)])
        await scheduler.stop()
    }

    @Test func pollNowKeepsTheMinimumSpacing() async throws {
        let clock = ManualClock()
        let fetcher = ScriptedFetcher(clock: clock)
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()
        _ = try await clock.nextDeadline()

        clock.advance(by: 2)
        #expect(await scheduler.pollNow() == nil)
        #expect(await fetcher.requestCount == 1)
        await scheduler.stop()
    }

    @Test func pollNowDoesNothingWhileStopped() async {
        let clock = ManualClock()
        let fetcher = ScriptedFetcher(clock: clock)
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)

        #expect(await scheduler.pollNow() == nil)
        #expect(await fetcher.requestCount == 0)
    }

    @Test func backgroundRefreshWaitsAtLeastFifteenMinutes() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let date = BackgroundRefreshPolicy.earliestBeginDate(now: now, configuration: .default)
        #expect(date == now.addingTimeInterval(15 * 60))
    }

    @Test func backgroundRefreshFollowsALongerInactiveInterval() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let configuration = PollConfiguration.fromSettings(activeSeconds: 60, inactiveSeconds: 1800)
        let date = BackgroundRefreshPolicy.earliestBeginDate(now: now, configuration: configuration)
        #expect(date == now.addingTimeInterval(1800))
    }

    @Test func backgroundRefreshWaitsOutARateLimit() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let blocked = now.addingTimeInterval(3600)
        let date = BackgroundRefreshPolicy.earliestBeginDate(
            now: now,
            configuration: .default,
            blockedUntil: blocked
        )
        #expect(date == blocked)

        let shortBlock = now.addingTimeInterval(60)
        let regular = BackgroundRefreshPolicy.earliestBeginDate(
            now: now,
            configuration: .default,
            blockedUntil: shortBlock
        )
        #expect(regular == now.addingTimeInterval(15 * 60))
    }
}
