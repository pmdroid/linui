import Foundation
import LinUICore
import Testing

struct PollSchedulerTests {
    @Test func rateLimitHonoursRetryAfterThenBacksOffExponentially() async throws {
        let clock = ManualClock()
        let start = clock.now
        let fetcher = ScriptedFetcher(clock: clock, steps: [
            .rateLimited(RateLimitedError(retryAfter: 120, snapshot: nil)),
            .rateLimited(RateLimitedError(retryAfter: nil, snapshot: nil)),
            .rateLimited(RateLimitedError(retryAfter: 10, snapshot: nil)),
            .items([pollItem("a")], nil),
            .items([pollItem("a")], nil),
        ])
        let log = EventLog()
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock) { await log.append($0) }
        await scheduler.start()

        // First 429: Retry-After (120 s) beats the 60 s base backoff.
        let first = try await clock.nextDeadline()
        #expect(first == start.addingTimeInterval(120))
        #expect(await fetcher.requestCount == 1)

        // A focus or mutation refresh does not jump the backoff.
        await scheduler.refreshNow()
        await scheduler.setActivity(.inactive)
        await scheduler.setActivity(.active)
        #expect(try await clock.nextDeadline() == first)
        clock.advance(by: 119)
        try await clock.settle()
        #expect(await fetcher.requestCount == 1)

        // Second 429 without Retry-After: base doubled to 120 s.
        clock.advance(by: 1)
        let second = try await clock.nextDeadline()
        #expect(await fetcher.requestCount == 2)
        #expect(second == first.addingTimeInterval(120))

        // Third 429: exponential 240 s beats Retry-After 10 s.
        clock.advance(to: second)
        let third = try await clock.nextDeadline()
        #expect(await fetcher.requestCount == 3)
        #expect(third == second.addingTimeInterval(240))

        // Success resets the backoff to the regular 60 s cadence.
        clock.advance(to: third)
        let fourth = try await clock.nextDeadline()
        #expect(await fetcher.requestCount == 4)
        #expect(fourth == third.addingTimeInterval(60))

        clock.advance(to: fourth)
        let fifth = try await clock.nextDeadline()
        #expect(fifth == fourth.addingTimeInterval(60))

        #expect(await fetcher.requestTimes == [start, first, second, third, fourth])
        #expect(await log.rateLimitedRetries == [first, second, third])
        #expect(await log.syncs.map(\.syncedAt) == [third, fourth])
        await scheduler.stop()
    }

    @Test func rateLimitWaitsForTheSpentBudgetToReset() async throws {
        let clock = ManualClock()
        let reset = clock.now.addingTimeInterval(900)
        let snapshot = RateLimitSnapshot(requestsLimit: 5000, requestsRemaining: 0, requestsResetAt: reset)
        let fetcher = ScriptedFetcher(clock: clock, steps: [
            .rateLimited(RateLimitedError(retryAfter: nil, snapshot: snapshot)),
        ])
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()

        #expect(try await clock.nextDeadline() == reset)
        await scheduler.stop()
    }

    @Test func successfulPollWithASpentBudgetWaitsForTheReset() async throws {
        let clock = ManualClock()
        let reset = clock.now.addingTimeInterval(600)
        let snapshot = RateLimitSnapshot(
            complexityLimit: 200_000,
            complexityRemaining: 40,
            complexityResetAt: reset,
            queryComplexity: 120
        )
        let fetcher = ScriptedFetcher(clock: clock, steps: [.items([], snapshot)])
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()

        #expect(try await clock.nextDeadline() == reset)
        await scheduler.refreshNow()
        #expect(try await clock.nextDeadline() == reset)
        await scheduler.stop()
    }

    @Test func steadyStateIsSixtyRequestsAnHour() async throws {
        let clock = ManualClock()
        let start = clock.now
        let hourEnd = start.addingTimeInterval(3600)
        let fetcher = ScriptedFetcher(clock: clock, fallback: .items([pollItem("a")], nil))
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()

        while true {
            let deadline = try await clock.nextDeadline()
            if deadline >= hourEnd {
                break
            }
            clock.advance(to: deadline)
        }

        let times = await fetcher.requestTimes
        #expect(times.count == 60)
        let gaps = zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) }
        #expect(gaps.allSatisfy { $0 == 60 })
        await scheduler.stop()
    }

    @Test func inactiveAppPollsEveryFiveMinutesAndFocusRefreshesAtOnce() async throws {
        let clock = ManualClock()
        let start = clock.now
        let fetcher = ScriptedFetcher(clock: clock)
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()
        _ = try await clock.nextDeadline()

        await scheduler.setActivity(.inactive)
        #expect(try await clock.nextDeadline() == start.addingTimeInterval(300))

        clock.advance(by: 100)
        await scheduler.setActivity(.active)
        let next = try await clock.nextDeadline()
        #expect(await fetcher.requestTimes == [start, start.addingTimeInterval(100)])
        #expect(next == start.addingTimeInterval(160))
        await scheduler.stop()
    }

    @Test func refreshAfterAMutationIsImmediateButSpaced() async throws {
        let clock = ManualClock()
        let start = clock.now
        let fetcher = ScriptedFetcher(clock: clock)
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()
        _ = try await clock.nextDeadline()

        // Two seconds after a poll, a refresh waits out the 5 s spacing.
        clock.advance(by: 2)
        await scheduler.refreshNow()
        #expect(try await clock.nextDeadline() == start.addingTimeInterval(5))
        clock.advance(by: 3)
        #expect(try await clock.nextDeadline() == start.addingTimeInterval(65))

        // Later on, a refresh goes out at once and restarts the 60 s cadence.
        clock.advance(by: 30)
        await scheduler.refreshNow()
        let next = try await clock.nextDeadline()
        #expect(await fetcher.requestTimes == [0, 5, 35].map { start.addingTimeInterval($0) })
        #expect(next == start.addingTimeInterval(95))
        await scheduler.stop()
    }

    @Test func settingsChangeReschedulesFromTheLastRequest() async throws {
        let clock = ManualClock()
        let start = clock.now
        let fetcher = ScriptedFetcher(clock: clock)
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()
        _ = try await clock.nextDeadline()

        clock.advance(by: 10)
        await scheduler.updateConfiguration(.fromSettings(activeSeconds: 120, inactiveSeconds: 600))
        #expect(try await clock.nextDeadline() == start.addingTimeInterval(120))

        clock.advance(by: 10)
        await scheduler.updateConfiguration(.fromSettings(activeSeconds: 30, inactiveSeconds: 600))
        #expect(try await clock.nextDeadline() == start.addingTimeInterval(30))
        await scheduler.stop()
    }

    @Test func diffAnnouncesOnlyRowsThatArriveAfterTheFirstLoad() async throws {
        let clock = ManualClock()
        let old = pollItem("old", minutesAgo: 10)
        let fresh = pollItem("fresh")
        let readFresh = pollItem("read-fresh", unread: false)
        let fetcher = ScriptedFetcher(clock: clock, steps: [
            .items([old], nil),
            .items([old, fresh, readFresh], nil),
        ])
        let log = EventLog()
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock) { await log.append($0) }
        await scheduler.start()

        try await clock.advance(to: clock.nextDeadline())
        _ = try await clock.nextDeadline()

        let syncs = await log.syncs
        #expect(syncs.count == 2)
        #expect(syncs[0].diff.isInitialLoad)
        #expect(syncs[0].diff.newUnread.isEmpty)
        #expect(syncs[1].diff.inserted.map(\.id) == ["fresh", "read-fresh"])
        #expect(syncs[1].diff.newUnread.map(\.id) == ["fresh"])
        await scheduler.stop()
    }

    @Test func seededCacheMakesTheFirstPollReportNewRows() async throws {
        let clock = ManualClock()
        let log = EventLog()
        let fetcher = ScriptedFetcher(clock: clock, steps: [.items([pollItem("a"), pollItem("b")], nil)])
        let scheduler = PollScheduler(
            fetcher: fetcher,
            clock: clock,
            cachedItems: [pollItem("a")]
        ) { await log.append($0) }
        await scheduler.start()
        _ = try await clock.nextDeadline()

        let diff = try #require(await log.syncs.first).diff
        #expect(!diff.isInitialLoad)
        #expect(diff.newUnread.map(\.id) == ["b"])
        await scheduler.stop()
    }

    @Test func otherFailuresKeepTheRegularCadence() async throws {
        let clock = ManualClock()
        let start = clock.now
        let log = EventLog()
        let fetcher = ScriptedFetcher(clock: clock, steps: [.failure("offline")])
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock) { await log.append($0) }
        await scheduler.start()

        let next = try await clock.nextDeadline()
        #expect(next == start.addingTimeInterval(60))
        #expect(await log.events.last == .failed(at: start, message: "offline", retryAt: next))
        await scheduler.stop()
    }

    @Test func stopCancelsTheTimer() async throws {
        let clock = ManualClock()
        let fetcher = ScriptedFetcher(clock: clock)
        let scheduler = PollScheduler(fetcher: fetcher, clock: clock)
        await scheduler.start()
        _ = try await clock.nextDeadline()

        await scheduler.stop()
        #expect(clock.pendingDeadlines.isEmpty)
        #expect(await scheduler.nextPollAt == nil)
        clock.advance(by: 3600)
        try await clock.settle()
        #expect(await fetcher.requestCount == 1)
    }
}
