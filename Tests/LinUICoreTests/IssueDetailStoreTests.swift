import Foundation
@testable import LinUICore
import Testing

struct IssueDetailStoreTests {
    @Test func firstSnapshotIsTheCachedIssueThenTheFreshOne() async {
        var stale = SampleWorkspace.arc482
        stale.title = "Stale title"
        let fetcher = StubFetcher { id in
            var fresh = SampleWorkspace.arc482
            fresh.id = id
            fresh.title = "Fresh title"
            return fresh
        }
        let store = IssueDetailStore(fetcher: fetcher)
        store.store(stale)
        #expect(store.cachedDetail(id: stale.id)?.title == "Stale title")

        var snapshots: [IssueDetailSnapshot] = []
        for await snapshot in store.snapshots(for: stale.id) {
            snapshots.append(snapshot)
        }
        #expect(snapshots.map(\.detail?.title) == ["Stale title", "Fresh title"])
        #expect(snapshots.map(\.isRefreshing) == [true, false])
        #expect(snapshots.allSatisfy { $0.errorMessage == nil && $0.issueID == stale.id })
        #expect(store.cachedDetail(id: stale.id)?.title == "Fresh title")
        #expect(fetcher.calls == [stale.id])
    }

    @Test func uncachedIssueStartsEmptyAndLoading() async {
        let store = IssueDetailStore(fetcher: StubFetcher { _ in SampleWorkspace.arc482 })
        var iterator = store.snapshots(for: "issue-arc-482").makeAsyncIterator()
        let first = await iterator.next()
        #expect(first?.detail == nil)
        #expect(first?.isRefreshing == true)
        let second = await iterator.next()
        #expect(second?.detail?.identifier == "ARC-482")
        #expect(await iterator.next() == nil)
    }

    @Test func failedRefreshKeepsTheCachedIssueAndReportsTheError() async {
        let store = IssueDetailStore(fetcher: StubFetcher { _ in throw StubError() })
        store.store(SampleWorkspace.arc482)
        var snapshots: [IssueDetailSnapshot] = []
        for await snapshot in store.snapshots(for: "issue-arc-482") {
            snapshots.append(snapshot)
        }
        #expect(snapshots.count == 2)
        #expect(snapshots.last?.detail?.identifier == "ARC-482")
        #expect(snapshots.last?.errorMessage == "Network is down.")
        #expect(snapshots.last?.isRefreshing == false)
    }

    @Test func concurrentRefreshesShareOneRequest() async throws {
        let gate = Gate()
        let fetcher = StubFetcher { _ in
            await gate.wait()
            return SampleWorkspace.arc482
        }
        let store = IssueDetailStore(fetcher: fetcher)
        let first = store.loadTask(id: "issue-arc-482")
        let second = store.loadTask(id: "issue-arc-482")
        #expect(first == second)
        #expect(store.loadTask(id: "other") != first)

        async let refreshed = store.refresh(id: "issue-arc-482")
        await gate.open()
        #expect(try await refreshed.identifier == "ARC-482")
        #expect(fetcher.calls.filter { $0 == "issue-arc-482" }.count == 1)

        // Once the shared request finishes, the next refresh goes to the network again.
        try await store.refresh(id: "issue-arc-482")
        #expect(fetcher.calls.filter { $0 == "issue-arc-482" }.count == 2)
    }

    @Test func cacheIsKeyedByTheRequestedID() async throws {
        let store = IssueDetailStore(fetcher: StubFetcher { _ in SampleWorkspace.arc482 })
        try await store.refresh(id: "ARC-482")
        #expect(store.cachedDetail(id: "ARC-482")?.id == "issue-arc-482")
    }

    @Test func leastRecentlyUsedIssueIsEvicted() {
        let store = IssueDetailStore(fetcher: StubFetcher { _ in throw StubError() }, capacity: 2)
        for id in ["a", "b", "a", "c"] {
            var detail = SampleWorkspace.arc482
            detail.id = id
            store.store(detail)
        }
        #expect(store.cachedDetail(id: "a") != nil)
        #expect(store.cachedDetail(id: "b") == nil)
        #expect(store.cachedDetail(id: "c") != nil)
    }

    @Test func sampleFetcherServesSampleIssues() async throws {
        let fetcher = SampleIssueFetcher(delay: .zero)
        #expect(try await fetcher.fetchIssue(id: "issue-arc-482").identifier == "ARC-482")
        await #expect(throws: SampleIssueFetcher.NotFound.self) {
            try await fetcher.fetchIssue(id: "missing")
        }
    }
}

private struct StubError: Error, LocalizedError {
    var errorDescription: String? {
        "Network is down."
    }
}

private final class StubFetcher: IssueDetailFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private let handler: @Sendable (String) async throws -> IssueDetail

    init(_ handler: @escaping @Sendable (String) async throws -> IssueDetail) {
        self.handler = handler
    }

    var calls: [String] {
        lock.withLock { recorded }
    }

    func fetchIssue(id: String) async throws -> IssueDetail {
        lock.withLock { recorded.append(id) }
        return try await handler(id)
    }
}

private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen {
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
