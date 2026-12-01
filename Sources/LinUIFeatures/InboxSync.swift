import Foundation
import LinearAPI
import LinUICore
import Observation

/// Main-actor face of `PollScheduler` for SwiftUI: the current rows, the
/// footer status, and the last diff (for local notifications).
///
/// `AppInbox` owns one per signed-in account, so polling keeps running while
/// the main window is closed.
@MainActor
@Observable
public final class InboxSync {
    public private(set) var items: [InboxItem]
    public private(set) var status = SyncStatus()
    /// Changes found by the most recent successful poll.
    public private(set) var lastDiff: InboxDiff?
    /// End of a rate-limit backoff or spent budget reported by the last poll.
    /// The iOS background refresh is not scheduled before it.
    public private(set) var blockedUntil: Date?
    /// Runs after every successful poll, with all polled rows and the diff.
    /// `AppInbox` feeds the controller and local notifications from it.
    @ObservationIgnored public var onSynced: (@MainActor ([InboxItem], InboxDiff) -> Void)?

    /// Read, snooze, and archive for the same inbox the fetcher polls.
    public let actions: any InboxActionPerforming
    /// Fetches the inbox again as raw responses, for debug exports. Nil for
    /// the sample inbox, which has no Linear responses.
    public let rawFetcher: (any InboxRawFetching)?

    private let fetcher: any InboxFetching
    private let clock: any PollClock
    private let cache: WorkspaceCacheSync?
    @ObservationIgnored private var scheduler: PollScheduler?

    /// - Parameters:
    ///   - initialItems: rows to show before the first poll returns,
    ///     for example from a cache. The first poll diffs against them.
    ///   - cache: receives every successful poll, in order, so the next
    ///     launch can draw the inbox without the network.
    public init(
        fetcher: any InboxFetching,
        actions: any InboxActionPerforming,
        clock: any PollClock = SystemPollClock(),
        initialItems: [InboxItem] = [],
        cache: WorkspaceCacheSync? = nil,
        rawFetcher: (any InboxRawFetching)? = nil
    ) {
        self.fetcher = fetcher
        self.actions = actions
        self.rawFetcher = rawFetcher
        self.clock = clock
        self.cache = cache
        items = initialItems
    }

    /// The signed-in user's Linear inbox. `AuthorizedTransport` adds the
    /// bearer token and refreshes it on expiry or a 401. Every response
    /// goes to `capture`, which keeps it only while Settings › Developer is on.
    public static func linear(
        tokenStore: TokenStore,
        transport: any HTTPTransport = URLSessionTransport(),
        initialItems: [InboxItem] = [],
        cache: WorkspaceCacheSync? = nil,
        capture: InboxResponseCapture? = nil
    ) -> InboxSync {
        let authorized = AuthorizedTransport(tokenStore: tokenStore, base: transport)
        let client = LinearInboxClient(transport: authorized, capture: capture)
        return InboxSync(
            fetcher: client,
            actions: LinearInboxActions(transport: authorized),
            initialItems: initialItems,
            cache: cache,
            rawFetcher: client
        )
    }

    /// The offline cache this inbox writes to, if any.
    public var workspaceCache: WorkspaceCacheSync? {
        cache
    }

    /// The fictional Northwind inbox, polled like a real one. Read, snooze, and
    /// archive change it in memory, so polls keep showing them.
    public static func sample() -> InboxSync {
        let inbox = SampleInbox()
        return InboxSync(fetcher: inbox, actions: inbox, initialItems: SampleWorkspace.items)
    }

    public func start(configuration: PollConfiguration, activity: AppActivity) {
        guard scheduler == nil else {
            return
        }
        let scheduler = PollScheduler(
            fetcher: fetcher,
            clock: clock,
            configuration: configuration,
            activity: activity,
            cachedItems: items.isEmpty ? nil : items
        ) { [weak self, cache] event in
            await self?.apply(event)
            // The scheduler awaits this handler, so polls reach the cache in order.
            if case let .synced(sync) = event, let cache {
                await cache.record(items: sync.items)
            }
        }
        self.scheduler = scheduler
        Task { await scheduler.start() }
    }

    public func stop() {
        guard let scheduler else {
            return
        }
        self.scheduler = nil
        Task { await scheduler.stop() }
    }

    public func setActivity(_ activity: AppActivity) {
        guard let scheduler else {
            return
        }
        Task { await scheduler.setActivity(activity) }
    }

    /// Polls as soon as rate limits allow. Call after read, snooze, or archive.
    public func refreshNow() {
        guard let scheduler else {
            return
        }
        Task { await scheduler.refreshNow() }
    }

    /// Polls once for an iOS background app refresh and returns when the
    /// rows are updated. Skips the request inside a rate-limit backoff.
    /// Returns `blockedUntil` after the poll.
    public func pollInBackground() async -> Date? {
        guard let scheduler else {
            return blockedUntil
        }
        if await scheduler.pollNow() == nil {
            // A poll that was already running (for example the first one after
            // a background launch) is waited for instead.
            while status.phase == .syncing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        return blockedUntil
    }

    public func updateConfiguration(_ configuration: PollConfiguration) {
        guard let scheduler else {
            return
        }
        Task { await scheduler.updateConfiguration(configuration) }
    }

    private func apply(_ event: PollEvent) {
        switch event {
        case .started:
            status.phase = .syncing
        case let .synced(sync):
            if sync.items != items {
                items = sync.items
            }
            lastDiff = sync.diff
            blockedUntil = sync.rateLimit?.exhaustedUntil
            status = SyncStatus(phase: .idle, lastSyncedAt: sync.syncedAt)
            onSynced?(sync.items, sync.diff)
        case let .rateLimited(_, retryAt):
            blockedUntil = retryAt
            status.phase = .rateLimited(retryAt: retryAt)
        case let .failed(_, message, retryAt):
            DebugLog.pollFailed(message)
            status.phase = .failed(message: message, retryAt: retryAt)
        }
    }
}
