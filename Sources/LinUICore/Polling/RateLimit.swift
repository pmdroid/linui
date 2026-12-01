import Foundation

/// Budget numbers a server reported with a response.
///
/// Linear sends `X-RateLimit-Requests-*`, `X-RateLimit-Complexity-*`, and
/// `X-Complexity`. Every field is optional because a proxy or an error page
/// can drop any of them.
public struct RateLimitSnapshot: Equatable, Sendable {
    public var requestsLimit: Int?
    public var requestsRemaining: Int?
    public var requestsResetAt: Date?
    public var complexityLimit: Int?
    public var complexityRemaining: Int?
    public var complexityResetAt: Date?
    /// Complexity points the request itself cost (`X-Complexity`).
    public var queryComplexity: Int?

    public init(
        requestsLimit: Int? = nil,
        requestsRemaining: Int? = nil,
        requestsResetAt: Date? = nil,
        complexityLimit: Int? = nil,
        complexityRemaining: Int? = nil,
        complexityResetAt: Date? = nil,
        queryComplexity: Int? = nil
    ) {
        self.requestsLimit = requestsLimit
        self.requestsRemaining = requestsRemaining
        self.requestsResetAt = requestsResetAt
        self.complexityLimit = complexityLimit
        self.complexityRemaining = complexityRemaining
        self.complexityResetAt = complexityResetAt
        self.queryComplexity = queryComplexity
    }

    /// True when no headers were read.
    public var isEmpty: Bool {
        self == RateLimitSnapshot()
    }

    /// When the request or complexity budget cannot pay for another poll,
    /// the latest reset among the spent budgets. Nil while budget is left.
    ///
    /// The complexity budget counts as spent when what is left is below the
    /// cost of the last query, because the next poll costs about the same.
    public var exhaustedUntil: Date? {
        var resets: [Date] = []
        if let remaining = requestsRemaining, remaining <= 0, let reset = requestsResetAt {
            resets.append(reset)
        }
        if let remaining = complexityRemaining, let reset = complexityResetAt,
           remaining <= 0 || remaining < (queryComplexity ?? 0)
        {
            resets.append(reset)
        }
        return resets.max()
    }
}

/// The server refused a request because a rate limit was hit
/// (HTTP 429, or a GraphQL error with code `RATELIMITED`).
public struct RateLimitedError: Error, Equatable, Sendable {
    /// Seconds from `Retry-After`, when the server sent one.
    public var retryAfter: TimeInterval?
    public var snapshot: RateLimitSnapshot?

    public init(retryAfter: TimeInterval?, snapshot: RateLimitSnapshot?) {
        self.retryAfter = retryAfter
        self.snapshot = snapshot
    }
}

/// One poll's worth of inbox rows plus the budget the server reported.
public struct InboxFetchResult: Equatable, Sendable {
    public var items: [InboxItem]
    public var rateLimit: RateLimitSnapshot?

    public init(items: [InboxItem], rateLimit: RateLimitSnapshot? = nil) {
        self.items = items
        self.rateLimit = rateLimit
    }
}

/// Loads the first page of the inbox. Throw `RateLimitedError` on 429.
public protocol InboxFetching: Sendable {
    func fetchInbox() async throws -> InboxFetchResult
}
