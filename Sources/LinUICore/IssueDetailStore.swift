import Foundation

/// Loads one issue with everything the detail pane shows.
public protocol IssueDetailFetching: Sendable {
    func fetchIssue(id: String) async throws -> IssueDetail
}

/// What the detail pane should show for one issue at a point in time.
public struct IssueDetailSnapshot: Equatable, Sendable {
    public var issueID: String
    public var detail: IssueDetail?
    public var isRefreshing: Bool
    public var errorMessage: String?

    public init(issueID: String, detail: IssueDetail?, isRefreshing: Bool, errorMessage: String?) {
        self.issueID = issueID
        self.detail = detail
        self.isRefreshing = isRefreshing
        self.errorMessage = errorMessage
    }
}

/// In-memory issue cache with stale-while-revalidate loading.
///
/// `cachedDetail(id:)` is synchronous so a view can draw a cached issue on the
/// first frame. `snapshots(for:)` yields the cached copy at once, then the
/// fresh copy when the network answers. Concurrent loads of one issue share a
/// single request, and a load keeps running after its view goes away so the
/// cache is warm the next time the issue opens.
///
/// With a `persistence` cache, every fetched issue is also written to disk,
/// so the next launch can show it without the network.
public final class IssueDetailStore: @unchecked Sendable {
    private let fetcher: any IssueDetailFetching
    private let capacity: Int
    private let persistence: WorkspaceCacheSync?
    private let lock = NSLock()
    // Guarded by `lock`.
    private var cache: [String: IssueDetail] = [:]
    private var recency: [String] = []
    private var inFlight: [String: Task<IssueDetail, Error>] = [:]

    /// - Parameters:
    ///   - restored: issues read from the offline cache, shown until a fetch
    ///     replaces them.
    ///   - persistence: receives every fetched issue. Nil keeps them in memory only.
    public init(
        fetcher: any IssueDetailFetching,
        capacity: Int = 200,
        restored: [IssueDetail] = [],
        persistence: WorkspaceCacheSync? = nil
    ) {
        self.fetcher = fetcher
        self.capacity = max(1, capacity)
        self.persistence = persistence
        for detail in restored {
            insert(detail, key: detail.id)
        }
    }

    public func cachedDetail(id: String) -> IssueDetail? {
        lock.withLock { cache[id] }
    }

    /// Puts a detail in the cache, for example one restored from disk.
    public func store(_ detail: IssueDetail) {
        lock.withLock { insert(detail, key: detail.id) }
    }

    /// Fetches the issue, sharing a request that is already running.
    @discardableResult
    public func refresh(id: String) async throws -> IssueDetail {
        let task = loadTask(id: id)
        do {
            let fetched = try await task.value
            let detail = lock.withLock {
                if inFlight[id] == task {
                    inFlight[id] = nil
                }
                // Keyed by the requested id, so a lookup by that id hits even if
                // the request used an identifier like `ARC-482`.
                var detail = fetched
                if detail.delegate != nil || cache[id]?.delegate != nil || cache[id]?
                    .hasDelegationHistory == true
                {
                    detail.hasDelegationHistory = true
                }
                insert(detail, key: id)
                return detail
            }
            await persistence?.recordIssue(detail)
            return detail
        } catch {
            lock.withLock {
                if inFlight[id] == task {
                    inFlight[id] = nil
                }
            }
            throw error
        }
    }

    /// Cached detail first (possibly `nil`), then the refreshed detail or an error.
    /// On failure the cached detail stays in the snapshot next to the message.
    public func snapshots(for id: String) -> AsyncStream<IssueDetailSnapshot> {
        AsyncStream { continuation in
            continuation.yield(
                IssueDetailSnapshot(
                    issueID: id,
                    detail: cachedDetail(id: id),
                    isRefreshing: true,
                    errorMessage: nil
                )
            )
            let work = Task {
                do {
                    let fresh = try await refresh(id: id)
                    continuation.yield(
                        IssueDetailSnapshot(
                            issueID: id,
                            detail: fresh,
                            isRefreshing: false,
                            errorMessage: nil
                        )
                    )
                } catch {
                    continuation.yield(
                        IssueDetailSnapshot(
                            issueID: id,
                            detail: cachedDetail(id: id),
                            isRefreshing: false,
                            errorMessage: Self.message(for: error)
                        )
                    )
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                work.cancel()
            }
        }
    }

    /// The running request for `id`, or a new one.
    func loadTask(id: String) -> Task<IssueDetail, Error> {
        lock.withLock {
            if let running = inFlight[id] {
                return running
            }
            let fetcher = fetcher
            let created = Task { try await fetcher.fetchIssue(id: id) }
            inFlight[id] = created
            return created
        }
    }

    private func insert(_ detail: IssueDetail, key: String) {
        cache[key] = detail
        recency.removeAll { $0 == key }
        recency.append(key)
        while recency.count > capacity {
            cache[recency.removeFirst()] = nil
        }
    }

    private static func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }
}
