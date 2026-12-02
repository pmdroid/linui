import Foundation
import Observation

public enum ReviewSyncStatus: Equatable, Sendable {
    case idle
    case loading
    /// No GitHub token. The Reviews bucket shows a connect prompt.
    case notConnected
    case upToDate(Date)
    case rateLimited(until: Date)
    case failed(String)
}

/// Polls GitHub for the Reviews bucket and keeps it merged with Linear.
///
/// Each poll runs both searches, looks up linked Linear issues when the
/// results changed, and rebuilds the queue with the local seen marks and the
/// latest Linear inbox. `ReviewPollPlanner` picks when the next poll goes out.
/// The inbox rules run last: `queue` holds what they leave visible, so the
/// list and the sidebar badge skip muted rows, which go to `mutedRows`.
@MainActor
@Observable
public final class ReviewQueueSync {
    public private(set) var queue: ReviewQueue = .empty
    /// Review requested rows the rules hide. The Muted bucket lists them.
    public private(set) var mutedRows: [ReviewRow] = []
    /// Muted row id → id of the rule that hides it.
    public private(set) var mutedRuleIDs: [ReviewRow.ID: InboxRule.ID] = [:]
    public private(set) var status: ReviewSyncStatus = .idle
    public private(set) var nextPollAt: Date?

    private let fetcher: any ReviewFetching
    private let linker: (any PullRequestLinking)?
    private let seenStore: (any ReviewSeenStore)?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Date) async throws -> Void

    @ObservationIgnored private var planner: ReviewPollPlanner
    @ObservationIgnored private var lastRequestAt: Date?
    @ObservationIgnored private var latest: ReviewFetchResult?
    private var links: [PullRequestLink] = []
    @ObservationIgnored private var notifications: [InboxItem] = []
    @ObservationIgnored private var seen: ReviewSeenMarks
    @ObservationIgnored private var rules: [InboxRule] = []
    @ObservationIgnored private var exceptions: Set<String> = []

    public init(
        fetcher: any ReviewFetching,
        linker: (any PullRequestLinking)?,
        seenStore: (any ReviewSeenStore)?,
        configuration: ReviewPollConfiguration = .default,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Date) async throws -> Void = ReviewQueueSync.sleep(until:)
    ) {
        self.fetcher = fetcher
        self.linker = linker
        self.seenStore = seenStore
        self.now = now
        self.sleep = sleep
        planner = ReviewPollPlanner(configuration: configuration)
        seen = seenStore?.load() ?? ReviewSeenMarks()
    }

    /// Polls until the task is cancelled. Restarting the task (for a manual
    /// refresh) waits for `minimumSpacing` and any rate-limit block first.
    public func run() async {
        do {
            try await sleep(planner.earliestRefresh(now: now(), lastRequestAt: lastRequestAt))
            while !Task.isCancelled {
                let next = await poll()
                try await sleep(next)
            }
        } catch {
            // Cancelled while sleeping.
        }
    }

    /// Runs one poll and returns when the next one may go out.
    @discardableResult
    public func poll() async -> Date {
        lastRequestAt = now()
        if latest == nil {
            status = .loading
        }
        let next: Date
        do {
            let result = try await fetcher.fetchReviews()
            if result.changed || latest == nil {
                await refreshLinks(for: result)
            }
            latest = result
            seen.prune(keeping: result.allKeys)
            seenStore?.save(seen)
            rebuild()
            next = planner.recordSuccess(at: now(), result: result)
            status = .upToDate(now())
        } catch let error as ReviewFetchError {
            next = handle(error)
        } catch where Task.isCancelled {
            // The run loop stops; keep the last status.
            next = planner.recordFailure(at: now())
        } catch {
            next = planner.recordFailure(at: now())
            status = .failed(error.localizedDescription)
        }
        nextPollAt = next
        return next
    }

    public var linkedIssuesByPullRequest: [PullRequestKey: LinkedIssue] {
        ReviewQueueBuilder.issuesByPullRequest(links).compactMapValues(\.first)
    }

    /// Merges a newer Linear inbox, for read state of linked issues.
    public func updateNotifications(_ items: [InboxItem]) {
        notifications = items
        rebuild()
    }

    /// Applies new inbox rules and shown-anyway exceptions at once, without
    /// waiting for a poll.
    public func setRules(_ rules: [InboxRule], exceptions: Set<String> = []) {
        guard rules != self.rules || exceptions != self.exceptions else {
            return
        }
        self.rules = rules
        self.exceptions = exceptions
        rebuild()
    }

    /// Marks the row's pull request seen, whether the row is listed or muted.
    /// Returns the unread Linear notification ids on its linked issues, for
    /// the caller to mark read.
    @discardableResult
    public func markSeen(rowID: ReviewRow.ID) -> [String] {
        guard let row = queue.row(id: rowID) ?? mutedRows.first(where: { $0.id == rowID }) else {
            return []
        }
        seen.markSeen(row.pullRequest, at: now())
        seenStore?.save(seen)
        rebuild()
        return row.unreadNotificationIDs
    }

    public nonisolated static func sleep(until deadline: Date) async throws {
        let interval = deadline.timeIntervalSinceNow
        guard interval > 0 else {
            try Task.checkCancellation()
            return
        }
        try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
    }

    private func handle(_ error: ReviewFetchError) -> Date {
        switch error {
        case let .rateLimited(retryAfter, budget):
            let next = planner.recordRateLimited(at: now(), retryAfter: retryAfter, budget: budget)
            status = .rateLimited(until: next)
            return next
        case .notConnected:
            latest = nil
            links = []
            queue = .empty
            mutedRows = []
            mutedRuleIDs = [:]
            status = .notConnected
        case .unauthorized:
            status = .failed("GitHub rejected the token. Connect GitHub again.")
        case let .http(code, message):
            status = .failed(message
                .isEmpty ? "GitHub answered \(code)." : "GitHub answered \(code): \(message)")
        case let .decoding(message):
            status = .failed(message)
        }
        return planner.recordFailure(at: now())
    }

    /// Looks up linked issues in one batch. A failed lookup keeps the last
    /// links, because the list is still useful without them.
    private func refreshLinks(for result: ReviewFetchResult) async {
        guard let linker else {
            return
        }
        let keys = result.allKeys.sorted { $0.id < $1.id }
        guard !keys.isEmpty else {
            links = []
            return
        }
        if let found = try? await linker.links(for: keys) {
            links = found
        }
    }

    private func rebuild() {
        guard let latest else {
            return
        }
        let built = ReviewQueueBuilder.queue(
            reviewRequested: latest.reviewRequested,
            authored: latest.authored,
            links: links,
            notifications: notifications,
            seen: seen,
            directReviewRequested: latest.directReviewRequested
        )
        let filtered = InboxRuleEngine.filter(built, rules: rules, exceptions: exceptions)
        queue = filtered.visible
        mutedRows = filtered.muted
        mutedRuleIDs = filtered.mutedBy
    }
}
