import Foundation

/// A finished poll that returned rows.
public struct PollSync: Equatable, Sendable {
    public var items: [InboxItem]
    /// Changes against the rows from the previous poll (or the seeded cache).
    public var diff: InboxDiff
    public var syncedAt: Date
    public var nextPollAt: Date
    public var rateLimit: RateLimitSnapshot?

    public init(
        items: [InboxItem],
        diff: InboxDiff,
        syncedAt: Date,
        nextPollAt: Date,
        rateLimit: RateLimitSnapshot?
    ) {
        self.items = items
        self.diff = diff
        self.syncedAt = syncedAt
        self.nextPollAt = nextPollAt
        self.rateLimit = rateLimit
    }
}

public enum PollEvent: Equatable, Sendable {
    case started(at: Date)
    case synced(PollSync)
    case rateLimited(at: Date, retryAt: Date)
    case failed(at: Date, message: String, retryAt: Date)
}

/// Polls the inbox on a timer.
///
/// - Active: every `activeInterval` (60 s by default, about 60 requests an hour).
/// - Inactive: every `inactiveInterval` (5 min by default).
/// - Becoming active and `refreshNow()` (call it after a mutation) poll at once,
///   but never sooner than `minimumSpacing` after the last request and never
///   inside a rate-limit backoff.
/// - A rate-limit response waits for `Retry-After`, the budget reset, or an
///   exponential backoff, whichever is longest.
///
/// Only one request is in flight at a time. A refresh asked for during a
/// request runs after it.
public actor PollScheduler {
    public typealias EventHandler = @Sendable (PollEvent) async -> Void

    private let fetcher: any InboxFetching
    private let clock: any PollClock
    private let onEvent: EventHandler
    private var planner: PollPlanner
    private var cachedItems: [InboxItem]?
    private var loop: Task<Void, Never>?
    private var generation = 0
    private var isRunning = false
    private var isFetching = false
    private var refreshRequested = false
    private var lastRequestAt: Date?

    /// When the next request is due. Nil while stopped or while a request is in flight.
    public private(set) var nextPollAt: Date?

    /// - Parameter cachedItems: rows already on disk, so the first poll can
    ///   report what is new. Pass nil when there is no cache.
    public init(
        fetcher: any InboxFetching,
        clock: any PollClock = SystemPollClock(),
        configuration: PollConfiguration = .default,
        activity: AppActivity = .active,
        cachedItems: [InboxItem]? = nil,
        onEvent: @escaping EventHandler = { _ in }
    ) {
        self.fetcher = fetcher
        self.clock = clock
        planner = PollPlanner(configuration: configuration, activity: activity)
        self.cachedItems = cachedItems
        self.onEvent = onEvent
    }

    public var configuration: PollConfiguration {
        planner.configuration
    }

    public var activity: AppActivity {
        planner.activity
    }

    /// Polls now, then keeps polling until `stop()`.
    public func start() {
        guard !isRunning else {
            return
        }
        isRunning = true
        schedule(at: planner.earliestRefresh(now: clock.now, lastRequestAt: lastRequestAt))
    }

    /// Cancels the timer and any request in flight.
    public func stop() {
        isRunning = false
        isFetching = false
        refreshRequested = false
        generation += 1
        loop?.cancel()
        loop = nil
        nextPollAt = nil
    }

    /// Polls as soon as spacing and rate limits allow. Call after a mutation
    /// (read, snooze, archive) so the inbox reflects it.
    public func refreshNow() {
        guard isRunning else {
            return
        }
        guard !isFetching else {
            refreshRequested = true
            return
        }
        let target = planner.earliestRefresh(now: clock.now, lastRequestAt: lastRequestAt)
        if let nextPollAt, nextPollAt <= target {
            return
        }
        schedule(at: target)
    }

    /// Switches between the active and inactive cadence. Becoming active
    /// refreshes at once, since the user is about to look at the inbox.
    public func setActivity(_ activity: AppActivity) {
        guard activity != planner.activity else {
            return
        }
        planner.activity = activity
        // A request in flight picks up the new interval when it finishes.
        guard isRunning, !isFetching else {
            return
        }
        switch activity {
        case .active:
            refreshNow()
        case .inactive:
            schedule(at: planner.rescheduled(now: clock.now, lastRequestAt: lastRequestAt))
        }
    }

    /// No request goes out before this moment because of a rate-limit
    /// response or a spent budget. Nil when nothing blocks.
    public var blockedUntil: Date? {
        planner.blockedUntil
    }

    /// Polls at once and returns when the poll is done, for a background
    /// refresh task that has to finish within its time limit. The next timed
    /// poll is planned from this one, as after any other poll.
    ///
    /// Returns nil without sending a request while stopped, while another
    /// request is in flight, and when rate limits or `minimumSpacing` do not
    /// allow one yet.
    @discardableResult
    public func pollNow() async -> PollEvent? {
        guard isRunning, !isFetching else {
            return nil
        }
        let now = clock.now
        guard planner.earliestRefresh(now: now, lastRequestAt: lastRequestAt) <= now else {
            return nil
        }
        loop?.cancel()
        loop = nil
        generation += 1
        return await poll(token: generation)
    }

    /// Applies new intervals from Settings, measured from the last request.
    public func updateConfiguration(_ configuration: PollConfiguration) {
        guard configuration != planner.configuration else {
            return
        }
        planner.configuration = configuration
        guard isRunning, !isFetching else {
            return
        }
        schedule(at: planner.rescheduled(now: clock.now, lastRequestAt: lastRequestAt))
    }

    private func schedule(at date: Date) {
        loop?.cancel()
        generation += 1
        let token = generation
        let clock = clock
        nextPollAt = date
        loop = Task {
            do {
                try await clock.sleep(until: date)
            } catch {
                return
            }
            await self.poll(token: token)
        }
    }

    /// Returns the event it reported, or nil when `stop()` or a newer poll
    /// overtook it.
    @discardableResult
    private func poll(token: Int) async -> PollEvent? {
        guard token == generation, isRunning else {
            return nil
        }
        isFetching = true
        refreshRequested = false
        nextPollAt = nil
        let startedAt = clock.now
        lastRequestAt = startedAt
        await onEvent(.started(at: startedAt))

        let event: PollEvent
        var next: Date
        do {
            let result = try await fetcher.fetchInbox()
            guard token == generation else {
                return nil
            }
            let now = clock.now
            next = planner.recordSuccess(at: now, rateLimit: result.rateLimit)
            let diff = InboxDiff.between(previous: cachedItems, current: result.items)
            cachedItems = result.items
            event = .synced(PollSync(
                items: result.items,
                diff: diff,
                syncedAt: now,
                nextPollAt: next,
                rateLimit: result.rateLimit
            ))
        } catch let error as RateLimitedError {
            guard token == generation else {
                return nil
            }
            let now = clock.now
            next = planner.recordRateLimited(at: now, error: error)
            event = .rateLimited(at: now, retryAt: next)
        } catch {
            // `stop()` bumps the generation, so a cancelled request ends here quietly.
            guard token == generation else {
                return nil
            }
            let now = clock.now
            next = planner.recordFailure(at: now)
            event = .failed(at: now, message: Self.describe(error), retryAt: next)
        }

        nextPollAt = next
        await onEvent(event)
        guard token == generation, isRunning else {
            return event
        }
        isFetching = false
        if refreshRequested {
            refreshRequested = false
            next = min(next, planner.earliestRefresh(now: clock.now, lastRequestAt: lastRequestAt))
        }
        // This task is about to end; detach it so `schedule` does not cancel it.
        loop = nil
        schedule(at: next)
        return event
    }

    private static func describe(_ error: any Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }
}
