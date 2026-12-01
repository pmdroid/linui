import Foundation

public enum AppActivity: Equatable, Sendable {
    /// The app is frontmost. Polls use `activeInterval`.
    case active
    /// The app is in the background or its window is hidden. Polls use `inactiveInterval`.
    case inactive
}

public struct PollConfiguration: Equatable, Sendable {
    /// Seconds between polls while the app is active. 60 s is about 60 requests an hour.
    public var activeInterval: TimeInterval
    /// Seconds between polls while the app is inactive.
    public var inactiveInterval: TimeInterval
    /// First wait after a rate-limit response when it is longer than `Retry-After`.
    /// Each consecutive rate-limit response doubles it.
    public var backoffBase: TimeInterval
    /// Longest exponential backoff. `Retry-After` and reset headers can ask for longer.
    public var backoffCeiling: TimeInterval
    /// Shortest gap between two requests. Keeps focus changes and quick
    /// mutations from sending a burst of polls.
    public var minimumSpacing: TimeInterval

    public init(
        activeInterval: TimeInterval = 60,
        inactiveInterval: TimeInterval = 300,
        backoffBase: TimeInterval = 60,
        backoffCeiling: TimeInterval = 30 * 60,
        minimumSpacing: TimeInterval = 5
    ) {
        self.activeInterval = activeInterval
        self.inactiveInterval = inactiveInterval
        self.backoffBase = backoffBase
        self.backoffCeiling = backoffCeiling
        self.minimumSpacing = minimumSpacing
    }

    public static let `default` = PollConfiguration()

    /// Choices offered in Settings for the active interval, in seconds.
    public static let activeIntervalChoices: [TimeInterval] = [30, 60, 120, 300]
    /// Choices offered in Settings for the inactive interval, in seconds.
    public static let inactiveIntervalChoices: [TimeInterval] = [300, 600, 900, 1800]
    /// No setting can poll faster than this. 30 s is 120 requests an hour.
    public static let shortestInterval: TimeInterval = 30

    /// Builds a configuration from stored Settings values. Values below
    /// `shortestInterval` are raised to it. An inactive interval shorter than the
    /// active one is raised to the active one.
    public static func fromSettings(
        activeSeconds: Double,
        inactiveSeconds: Double
    ) -> PollConfiguration {
        let active = max(activeSeconds, shortestInterval)
        let inactive = max(inactiveSeconds, active)
        return PollConfiguration(activeInterval: active, inactiveInterval: inactive)
    }

    public func interval(for activity: AppActivity) -> TimeInterval {
        switch activity {
        case .active:
            activeInterval
        case .inactive:
            inactiveInterval
        }
    }
}

/// Decides when the next poll may go out. Pure value type; `PollScheduler` drives it.
public struct PollPlanner: Equatable, Sendable {
    public var configuration: PollConfiguration
    public var activity: AppActivity
    /// Rate-limit responses in a row. Reset by a successful poll.
    public private(set) var consecutiveRateLimits = 0
    /// No request may go out before this moment. Set by a rate-limit response
    /// or by a successful response that reports a spent budget.
    public private(set) var blockedUntil: Date?

    public init(configuration: PollConfiguration = .default, activity: AppActivity = .active) {
        self.configuration = configuration
        self.activity = activity
    }

    public var interval: TimeInterval {
        configuration.interval(for: activity)
    }

    /// Next poll after a successful response at `now`.
    public mutating func recordSuccess(at now: Date, rateLimit: RateLimitSnapshot?) -> Date {
        consecutiveRateLimits = 0
        let regular = now.addingTimeInterval(interval)
        if let reset = rateLimit?.exhaustedUntil, reset > regular {
            blockedUntil = reset
            return reset
        }
        blockedUntil = nil
        return regular
    }

    /// Next poll after a rate-limit response at `now`.
    ///
    /// Waits for the longest of: exponential backoff
    /// (`backoffBase * 2^(n-1)`, capped at `backoffCeiling`), the server's
    /// `Retry-After`, and the reset time of any spent budget.
    public mutating func recordRateLimited(at now: Date, error: RateLimitedError) -> Date {
        consecutiveRateLimits += 1
        var wait = exponentialBackoff(attempt: consecutiveRateLimits)
        if let retryAfter = error.retryAfter {
            wait = max(wait, retryAfter)
        }
        if let reset = error.snapshot?.exhaustedUntil {
            wait = max(wait, reset.timeIntervalSince(now))
        }
        let next = now.addingTimeInterval(wait)
        blockedUntil = next
        return next
    }

    /// Next poll after any other failure. Network and auth errors keep the
    /// regular cadence; a rate-limit block from earlier still applies.
    public func recordFailure(at now: Date) -> Date {
        later(now.addingTimeInterval(interval), blockedUntil)
    }

    /// Earliest moment an on-demand refresh (focus, mutation) may go out.
    public func earliestRefresh(now: Date, lastRequestAt: Date?) -> Date {
        let spaced = lastRequestAt?.addingTimeInterval(configuration.minimumSpacing)
        return later(later(now, blockedUntil), spaced)
    }

    /// Next regular poll when the interval changes (activity or Settings),
    /// measured from the last request.
    public func rescheduled(now: Date, lastRequestAt: Date?) -> Date {
        guard let lastRequestAt else {
            return later(now, blockedUntil)
        }
        let regular = lastRequestAt.addingTimeInterval(interval)
        return later(later(regular, now), blockedUntil)
    }

    func exponentialBackoff(attempt: Int) -> TimeInterval {
        let exponent = Double(max(attempt - 1, 0))
        return min(configuration.backoffBase * pow(2, exponent), configuration.backoffCeiling)
    }

    private func later(_ date: Date, _ other: Date?) -> Date {
        guard let other else {
            return date
        }
        return max(date, other)
    }
}
