import Foundation

/// GitHub's rate-limit headers from one response.
///
/// GitHub sends `x-ratelimit-limit`, `-remaining`, `-used`, `-reset` (UTC
/// epoch seconds), and `-resource` (`core`, `search`, `graphql`, ...). The
/// search API has its own budget of 30 requests a minute for a signed-in
/// user. Every field is optional because a proxy or error page can drop any
/// of them.
public struct GitHubRateBudget: Equatable, Sendable {
    public var resource: String?
    public var limit: Int?
    public var remaining: Int?
    public var used: Int?
    public var resetAt: Date?

    public init(
        resource: String? = nil,
        limit: Int? = nil,
        remaining: Int? = nil,
        used: Int? = nil,
        resetAt: Date? = nil
    ) {
        self.resource = resource
        self.limit = limit
        self.remaining = remaining
        self.used = used
        self.resetAt = resetAt
    }

    /// The reset time when fewer than `cost` requests are left, else nil.
    public func exhaustedUntil(cost: Int) -> Date? {
        guard let remaining, let resetAt, remaining < max(cost, 1) else {
            return nil
        }
        return resetAt
    }
}

/// Both search lists from one poll.
public struct ReviewFetchResult: Equatable, Sendable {
    public var reviewRequested: [ReviewPullRequest]
    public var authored: [ReviewPullRequest]
    /// Pull requests that ask me personally (`user-review-requested:@me`),
    /// to tell them from team requests. Nil when that search failed or may
    /// have missed results, so no request is called team-only.
    public var directReviewRequested: Set<PullRequestKey>?
    /// Budget reported by the last response of the poll.
    public var budget: GitHubRateBudget?
    /// Requests the poll sent, including `304 Not Modified` answers. The
    /// next poll is expected to cost about the same.
    public var requestCount: Int
    /// False when every list answered `304 Not Modified` and the lists are
    /// the ones from the previous poll.
    public var changed: Bool

    public init(
        reviewRequested: [ReviewPullRequest],
        authored: [ReviewPullRequest],
        directReviewRequested: Set<PullRequestKey>? = nil,
        budget: GitHubRateBudget? = nil,
        requestCount: Int = 3,
        changed: Bool = true
    ) {
        self.reviewRequested = reviewRequested
        self.authored = authored
        self.directReviewRequested = directReviewRequested
        self.budget = budget
        self.requestCount = requestCount
        self.changed = changed
    }

    public var allKeys: Set<PullRequestKey> {
        Set((reviewRequested + authored).map(\.key))
    }
}

public enum ReviewFetchError: Error, Equatable, Sendable {
    /// No GitHub token. The Reviews bucket shows a connect prompt.
    case notConnected
    /// GitHub answered 401: the token was revoked or expired.
    case unauthorized
    /// GitHub answered 429, or 403 with a rate-limit signal.
    case rateLimited(retryAfter: TimeInterval?, budget: GitHubRateBudget?)
    case http(status: Int, message: String)
    case decoding(String)
}

/// Loads both search lists. The app uses `GitHubReviewClient`.
public protocol ReviewFetching: Sendable {
    func fetchReviews() async throws -> ReviewFetchResult
}

/// Finds the Linear issues that have these pull requests attached.
public protocol PullRequestLinking: Sendable {
    func links(for keys: [PullRequestKey]) async throws -> [PullRequestLink]
}

public struct ReviewPollConfiguration: Equatable, Sendable {
    /// Seconds between polls. Each poll costs at least three search
    /// requests, so 120 s spends 1.5 of GitHub's 30 search requests a minute.
    public var interval: TimeInterval
    /// First wait after a rate-limit answer without `Retry-After`. GitHub
    /// asks for at least a minute. Each answer in a row doubles it.
    public var backoffBase: TimeInterval
    /// Longest exponential backoff. `Retry-After` and reset times can ask for longer.
    public var backoffCeiling: TimeInterval
    /// Shortest gap between two polls, so repeated refreshes do not burst.
    public var minimumSpacing: TimeInterval

    public init(
        interval: TimeInterval = 120,
        backoffBase: TimeInterval = 60,
        backoffCeiling: TimeInterval = 30 * 60,
        minimumSpacing: TimeInterval = 10
    ) {
        self.interval = max(interval, Self.shortestInterval)
        self.backoffBase = backoffBase
        self.backoffCeiling = backoffCeiling
        self.minimumSpacing = minimumSpacing
    }

    /// No configuration polls GitHub faster than once a minute.
    public static let shortestInterval: TimeInterval = 60

    public static let `default` = ReviewPollConfiguration()
}

/// Decides when the next GitHub poll may go out. Pure value type.
///
/// Follows GitHub's guidance for rate limits: wait for `Retry-After` when it
/// is sent; when `x-ratelimit-remaining` is 0, wait until
/// `x-ratelimit-reset`; otherwise wait at least a minute and back off
/// exponentially while the limit keeps being hit.
public struct ReviewPollPlanner: Equatable, Sendable {
    public var configuration: ReviewPollConfiguration
    /// Rate-limit answers in a row. Reset by a successful poll.
    public private(set) var consecutiveRateLimits = 0
    /// No request may go out before this moment.
    public private(set) var blockedUntil: Date?

    public init(configuration: ReviewPollConfiguration = .default) {
        self.configuration = configuration
    }

    /// Next poll after a successful poll at `now`. Waits for the reset when
    /// the budget left cannot pay for another poll of the same size.
    public mutating func recordSuccess(at now: Date, result: ReviewFetchResult) -> Date {
        consecutiveRateLimits = 0
        let regular = now.addingTimeInterval(configuration.interval)
        if let reset = result.budget?.exhaustedUntil(cost: result.requestCount), reset > regular {
            blockedUntil = reset
            return reset
        }
        blockedUntil = nil
        return regular
    }

    /// Next poll after a rate-limit answer at `now`: the longest of the
    /// exponential backoff, `Retry-After`, and the reset of a spent budget.
    public mutating func recordRateLimited(
        at now: Date,
        retryAfter: TimeInterval?,
        budget: GitHubRateBudget?
    ) -> Date {
        consecutiveRateLimits += 1
        let exponent = Double(consecutiveRateLimits - 1)
        var wait = min(configuration.backoffBase * pow(2, exponent), configuration.backoffCeiling)
        if let retryAfter {
            wait = max(wait, retryAfter)
        }
        if let reset = budget?.exhaustedUntil(cost: 1) {
            wait = max(wait, reset.timeIntervalSince(now))
        }
        let next = now.addingTimeInterval(wait)
        blockedUntil = next
        return next
    }

    /// Next poll after any other failure. Keeps the regular cadence; an
    /// earlier rate-limit block still applies.
    public func recordFailure(at now: Date) -> Date {
        later(now.addingTimeInterval(configuration.interval), blockedUntil)
    }

    /// Earliest moment a manual refresh may go out.
    public func earliestRefresh(now: Date, lastRequestAt: Date?) -> Date {
        let spaced = lastRequestAt?.addingTimeInterval(configuration.minimumSpacing)
        return later(later(now, blockedUntil), spaced)
    }

    private func later(_ date: Date, _ other: Date?) -> Date {
        guard let other else {
            return date
        }
        return max(date, other)
    }
}
