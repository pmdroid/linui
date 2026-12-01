import Foundation
import LinearAPI
import LinUICore
import Observation

/// Main-actor face of `PollScheduler` for SwiftUI: the current rows, the
/// footer status, and the last diff (for local notifications later).
@MainActor
@Observable
public final class InboxSync {
    public private(set) var items: [InboxItem]
    public private(set) var status = SyncStatus()
    /// Changes found by the most recent successful poll.
    public private(set) var lastDiff: InboxDiff?

    /// Read, snooze, and archive for the same inbox the fetcher polls.
    public let actions: any InboxActionPerforming

    private let fetcher: any InboxFetching
    private let clock: any PollClock
    @ObservationIgnored private var scheduler: PollScheduler?

    /// - Parameter initialItems: rows to show before the first poll returns,
    ///   for example from a cache. The first poll diffs against them.
    public init(
        fetcher: any InboxFetching,
        actions: any InboxActionPerforming,
        clock: any PollClock = SystemPollClock(),
        initialItems: [InboxItem] = []
    ) {
        self.fetcher = fetcher
        self.actions = actions
        self.clock = clock
        items = initialItems
    }

    /// The signed-in user's Linear inbox. `AuthorizedTransport` adds the
    /// bearer token and refreshes it on expiry or a 401.
    public static func linear(
        tokenStore: TokenStore,
        transport: any HTTPTransport = URLSessionTransport()
    ) -> InboxSync {
        let authorized = AuthorizedTransport(tokenStore: tokenStore, base: transport)
        return InboxSync(
            fetcher: LinearInboxClient(transport: authorized),
            actions: LinearInboxActions(transport: authorized)
        )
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
        ) { [weak self] event in
            await self?.apply(event)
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
            status = SyncStatus(phase: .idle, lastSyncedAt: sync.syncedAt)
        case let .rateLimited(_, retryAt):
            status.phase = .rateLimited(retryAt: retryAt)
        case let .failed(_, message, retryAt):
            status.phase = .failed(message: message, retryAt: retryAt)
        }
    }
}
