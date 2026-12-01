import Foundation

/// One page of `inboxNotifications`.
public struct InboxPage: Equatable, Sendable {
    public var items: [InboxItem]
    public var hasNextPage: Bool
    public var endCursor: String?
    /// Budget headers from the response that carried this page.
    public var rateLimit: RateLimitSnapshot?

    public init(
        items: [InboxItem],
        hasNextPage: Bool,
        endCursor: String?,
        rateLimit: RateLimitSnapshot? = nil
    ) {
        self.items = items
        self.hasNextPage = hasNextPage
        self.endCursor = endCursor
        self.rateLimit = rateLimit
    }
}

public enum InboxPaginationError: Error, Equatable, Sendable, LocalizedError {
    /// The server said there is another page but sent no cursor for it.
    case missingCursor(afterPage: Int)
    /// The server sent the same cursor twice, so the next request would loop.
    case repeatedCursor(String)
    /// More pages than `InboxPaginator.maxPages`. Stops a runaway loop.
    case tooManyPages(Int)

    public var errorDescription: String? {
        switch self {
        case let .missingCursor(page):
            "Linear said the inbox continues after page \(page) but sent no cursor."
        case .repeatedCursor:
            "Linear returned the same inbox page twice."
        case let .tooManyPages(limit):
            "The inbox has more than \(limit) pages. LinUI stopped loading it."
        }
    }
}

/// Follows `pageInfo.endCursor` until `hasNextPage` is false, so the whole
/// inbox loads and not only the first page.
public struct InboxPaginator: Sendable {
    /// `first:` for every request. Linear's default and the plan's value.
    public static let pageSize = 50

    /// 100 pages of 50 is 5,000 notification groups. Each poll loads every
    /// page, so the cap also bounds one poll's share of the hourly budget.
    public var maxPages: Int

    public init(maxPages: Int = 100) {
        self.maxPages = maxPages
    }

    /// Calls `fetch` with `nil`, then with each page's `endCursor`, and returns
    /// every row once, in server order, with the newest rate-limit snapshot.
    /// A row that shows up on two pages (new notifications can shift the
    /// cursor window) keeps its first copy, so counts are not inflated.
    public func loadAll(
        _ fetch: @Sendable (_ after: String?) async throws -> InboxPage
    ) async throws -> InboxFetchResult {
        var items: [InboxItem] = []
        var seenIDs: Set<String> = []
        var seenCursors: Set<String> = []
        var cursor: String?
        var pages = 0
        var rateLimit: RateLimitSnapshot?

        while true {
            if pages >= maxPages {
                throw InboxPaginationError.tooManyPages(maxPages)
            }
            try Task.checkCancellation()
            let page = try await fetch(cursor)
            pages += 1
            rateLimit = page.rateLimit ?? rateLimit
            for item in page.items where seenIDs.insert(item.id).inserted {
                items.append(item)
            }
            guard page.hasNextPage else {
                return InboxFetchResult(items: items, rateLimit: rateLimit)
            }
            guard let next = page.endCursor, !next.isEmpty else {
                throw InboxPaginationError.missingCursor(afterPage: pages)
            }
            guard seenCursors.insert(next).inserted else {
                throw InboxPaginationError.repeatedCursor(next)
            }
            cursor = next
        }
    }
}
