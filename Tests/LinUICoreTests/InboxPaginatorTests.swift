import Foundation
@testable import LinUICore
import Testing

struct InboxPaginatorTests {
    @Test func loadsEveryPageInOrder() async throws {
        let pages = PageScript([
            nil: page(ids: 0 ..< 50, next: "c1"),
            "c1": page(ids: 50 ..< 100, next: "c2"),
            "c2": page(ids: 100 ..< 130, next: nil),
        ])
        let items = try await InboxPaginator().loadAll { try pages.fetch($0) }.items

        #expect(items.count == 130)
        #expect(items.map(\.id) == (0 ..< 130).map { "n-\($0)" })
        #expect(pages.cursors == [nil, "c1", "c2"])
    }

    @Test func resultCarriesTheNewestRateLimitSnapshot() async throws {
        var first = page(ids: 0 ..< 50, next: "c1")
        first.rateLimit = RateLimitSnapshot(requestsRemaining: 10)
        var last = page(ids: 50 ..< 51, next: nil)
        last.rateLimit = RateLimitSnapshot(requestsRemaining: 9)
        let pages = PageScript([nil: first, "c1": last])

        let result = try await InboxPaginator().loadAll { try pages.fetch($0) }

        #expect(result.items.count == 51)
        #expect(result.rateLimit?.requestsRemaining == 9)
    }

    @Test func singleShortPageMakesOneRequest() async throws {
        let pages = PageScript([nil: page(ids: 0 ..< 3, next: nil)])
        let items = try await InboxPaginator().loadAll { try pages.fetch($0) }.items
        #expect(items.count == 3)
        #expect(pages.cursors == [nil])
    }

    @Test func emptyInboxIsEmpty() async throws {
        let pages = PageScript([nil: InboxPage(items: [], hasNextPage: false, endCursor: nil)])
        let items = try await InboxPaginator().loadAll { try pages.fetch($0) }.items
        #expect(items.isEmpty)
    }

    @Test func rowRepeatedOnTheNextPageIsKeptOnce() async throws {
        // A new notification arriving between requests shifts the window, so
        // the last row of page 1 comes back as the first row of page 2.
        let pages = PageScript([
            nil: page(ids: 0 ..< 50, next: "c1"),
            "c1": page(ids: 49 ..< 60, next: nil),
        ])
        let items = try await InboxPaginator().loadAll { try pages.fetch($0) }.items
        #expect(items.count == 60)
        #expect(Set(items.map(\.id)).count == 60)
        let outline = InboxOrganizer.outline(for: items)
        #expect(outline.all.unreadCount == 60)
    }

    @Test func missingCursorWithMorePagesFails() async {
        let pages = PageScript([nil: InboxPage(items: [], hasNextPage: true, endCursor: nil)])
        await #expect(throws: InboxPaginationError.missingCursor(afterPage: 1)) {
            try await InboxPaginator().loadAll { try pages.fetch($0) }
        }
    }

    @Test func repeatedCursorFailsInsteadOfLooping() async {
        let pages = PageScript([
            nil: page(ids: 0 ..< 2, next: "c1"),
            "c1": page(ids: 2 ..< 4, next: "c1"),
        ])
        await #expect(throws: InboxPaginationError.repeatedCursor("c1")) {
            try await InboxPaginator().loadAll { try pages.fetch($0) }
        }
        #expect(pages.cursors == [nil, "c1"])
    }

    @Test func pageLimitStopsARunawayInbox() async {
        let counter = PageScript([:]) { cursor in
            let index = Int(cursor ?? "0") ?? 0
            return InboxPage(items: [], hasNextPage: true, endCursor: String(index + 1))
        }
        await #expect(throws: InboxPaginationError.tooManyPages(3)) {
            try await InboxPaginator(maxPages: 3).loadAll { try counter.fetch($0) }
        }
        #expect(counter.cursors.count == 3)
    }

    @Test func fetchErrorPropagates() async {
        struct Boom: Error {}
        await #expect(throws: Boom.self) {
            try await InboxPaginator().loadAll { _ in throw Boom() }
        }
    }

    @Test func errorsDescribeThemselves() {
        #expect(InboxPaginationError.missingCursor(afterPage: 2).errorDescription?.contains("page 2") == true)
        #expect(InboxPaginationError.tooManyPages(200).errorDescription?.contains("200") == true)
        #expect(InboxPaginationError.repeatedCursor("x").errorDescription != nil)
    }

    @Test func pageSizeIsFifty() {
        #expect(InboxPaginator.pageSize == 50)
    }
}

/// Serves scripted pages by cursor and records which cursors were asked for.
final class PageScript: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String?] = []
    private let pages: [String?: InboxPage]
    private let fallback: (@Sendable (String?) -> InboxPage)?

    init(_ pages: [String?: InboxPage], fallback: (@Sendable (String?) -> InboxPage)? = nil) {
        self.pages = pages
        self.fallback = fallback
    }

    var cursors: [String?] {
        lock.withLock { recorded }
    }

    func fetch(_ cursor: String?) throws -> InboxPage {
        lock.withLock { recorded.append(cursor) }
        if let page = pages[cursor] {
            return page
        }
        if let fallback {
            return fallback(cursor)
        }
        throw UnexpectedCursor(cursor: cursor)
    }

    struct UnexpectedCursor: Error {
        var cursor: String?
    }
}

func page(ids: Range<Int>, next: String?) -> InboxPage {
    InboxPage(
        items: ids.map { index in
            item(
                id: "n-\(index)",
                projectID: "p\(index % 3)",
                projectName: "P\(index % 3)",
                minutesAgo: index
            )
        },
        hasNextPage: next != nil,
        endCursor: next
    )
}
