import Foundation
import Observation

/// The Linear agent sessions of one workspace, kept fresh by polling.
///
/// It lists the workspace's newest sessions, loads the selected session's
/// timeline and plan, and posts replies into a session's thread. The list
/// starts from the cache, so the panel has rows before the first refresh.
///
/// Polling is adaptive (`LinearAgentSessionPolling`): every few seconds
/// while the panel is open and an agent is running, every few minutes when
/// the panel is closed, which still keeps the toolbar count and the issue
/// chip current.
@MainActor
@Observable
public final class LinearAgentSessionsStore {
    public enum ReplyStatus: Equatable, Sendable {
        case idle
        case sending
        case failed(String)
    }

    /// How many sessions the list keeps: the newest by `updatedAt`.
    public static let listLimit = 50

    /// Every known session, newest first. Filter with `LinearAgentSessionFilter`.
    public private(set) var sessions: [LinearAgentSession] = []
    /// Loaded timelines by session ID.
    public private(set) var details: [String: LinearAgentSessionDetail] = [:]
    public private(set) var selectedID: String?
    public private(set) var isPanelVisible = false
    public private(set) var isRefreshing = false
    public private(set) var lastRefreshedAt: Date?
    /// The last refresh's error, cleared by the next one that works.
    public private(set) var errorMessage: String?
    public private(set) var replyStatus: ReplyStatus = .idle
    /// The signed-in Linear user, for the Mine filter.
    public var viewerID: String?

    @ObservationIgnored private let fetcher: any LinearAgentSessionFetching
    @ObservationIgnored private let replies: (any CommentCreating)?
    @ObservationIgnored private let cache: any LinearAgentSessionCaching
    @ObservationIgnored private let clock: any PollClock
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var restored = false
    /// The last refresh's error, for the rate-limit backoff.
    @ObservationIgnored private var lastError: (any Error)?

    /// - Parameters:
    ///   - replies: posts replies with `commentCreate`. Nil turns replies off.
    public init(
        fetcher: any LinearAgentSessionFetching,
        replies: (any CommentCreating)?,
        cache: any LinearAgentSessionCaching = InMemoryLinearAgentSessionCache(),
        viewerID: String? = nil,
        clock: any PollClock = SystemPollClock()
    ) {
        self.fetcher = fetcher
        self.replies = replies
        self.cache = cache
        self.viewerID = viewerID
        self.clock = clock
    }

    /// Restores the cached list and starts polling. Calling it again restarts
    /// the poll with an immediate refresh.
    public func start() {
        restartPolling()
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    public var runningCount: Int {
        LinearAgentSessionList.runningCount(sessions)
    }

    public var selectedSession: LinearAgentSession? {
        selectedID.flatMap(session(id:))
    }

    public var selectedDetail: LinearAgentSessionDetail? {
        selectedID.flatMap { details[$0] }
    }

    public func session(id: String) -> LinearAgentSession? {
        details[id]?.session ?? sessions.first { $0.id == id }
    }

    /// Shows a session's timeline, loading it now.
    public func select(_ id: String?) {
        guard id != selectedID else {
            return
        }
        selectedID = id
        replyStatus = .idle
        if isPanelVisible {
            restartPolling()
        }
    }

    /// The panel polls fast while it is on screen. Opening it refreshes at once.
    public func setPanelVisible(_ visible: Bool) {
        guard visible != isPanelVisible else {
            return
        }
        isPanelVisible = visible
        if visible || pollTask != nil {
            restartPolling()
        }
    }

    /// Why the reply box is off for `session`, or nil when it can post.
    public func replyUnavailableReason(for session: LinearAgentSession) -> String? {
        if replies == nil {
            return "Replies are off in this workspace."
        }
        if session.issue == nil || session.threadCommentID == nil {
            return "This session has no comment thread to reply in. Open it in Linear."
        }
        return nil
    }

    /// Posts `text` as a comment in the session's thread. Linear turns it
    /// into a prompt for the agent, which the next refresh shows in the
    /// timeline. Returns whether the comment was created.
    @discardableResult
    public func sendReply(_ text: String, to sessionID: String) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, replyStatus != .sending else {
            return false
        }
        guard let target = session(id: sessionID) else {
            replyStatus = .failed("Session not found.")
            return false
        }
        guard let replies, let issueID = target.issue?.id, let parentID = target.threadCommentID else {
            replyStatus = .failed(replyUnavailableReason(for: target) ?? "Replies are off.")
            return false
        }
        replyStatus = .sending
        do {
            _ = try await replies.createComment(NewComment(
                id: UUID().uuidString.lowercased(),
                issueID: issueID,
                parentID: parentID,
                body: body
            ))
        } catch {
            replyStatus = .failed(Self.message(for: error))
            return false
        }
        replyStatus = .idle
        await refreshDetail(id: sessionID)
        return true
    }

    /// Fetches the list and the selected session's timeline once.
    public func refresh() async {
        await restoreIfNeeded()
        lastError = nil
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let fresh = try await fetcher.fetchSessions(limit: Self.listLimit)
            sessions = LinearAgentSessionList.merged(fresh: fresh, limit: Self.listLimit)
            lastRefreshedAt = clock.now
            errorMessage = nil
            await cache.save(sessions)
        } catch {
            record(error)
        }
        if let selectedID {
            await refreshDetail(id: selectedID)
        }
    }

    /// Fetches one session's timeline and plan.
    public func refreshDetail(id: String) async {
        do {
            let detail = try await fetcher.fetchSession(id: id)
            details[id] = detail
            if let index = sessions.firstIndex(where: { $0.id == id }) {
                sessions[index] = detail.session
            } else {
                sessions = LinearAgentSessionList.merged(
                    fresh: sessions + [detail.session],
                    limit: Self.listLimit + 1
                )
            }
        } catch {
            record(error)
        }
    }

    /// When to poll next: the adaptive interval, or later during a
    /// rate-limit backoff.
    func nextDelay(after error: (any Error)?) -> Duration {
        let interval = LinearAgentSessionPolling.interval(
            panelVisible: isPanelVisible,
            anyRunning: runningCount > 0
        )
        if let limited = error as? RateLimitedError, let retryAfter = limited.retryAfter {
            return max(interval, .seconds(retryAfter))
        }
        return interval
    }

    private func restartPolling() {
        pollTask?.cancel()
        let clock = clock
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.pollOnce() else {
                    return
                }
                do {
                    try await clock.sleep(until: clock.now.addingTimeInterval(delay))
                } catch {
                    return
                }
            }
        }
    }

    /// One refresh; returns the seconds until the next.
    private func pollOnce() async -> TimeInterval {
        await refresh()
        return Double(nextDelay(after: lastError).components.seconds)
    }

    private func record(_ error: any Error) {
        lastError = error
        // A cancelled request is a restarted poll, not a failure.
        if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
            return
        }
        errorMessage = Self.message(for: error)
    }

    private func restoreIfNeeded() async {
        guard !restored else {
            return
        }
        restored = true
        if sessions.isEmpty, let cached = await cache.load() {
            sessions = cached
        }
    }

    private static func message(for error: any Error) -> String {
        if error is RateLimitedError {
            return "Linear's rate limit was reached. Trying again shortly."
        }
        if let described = (error as? LocalizedError)?.errorDescription, !described.isEmpty {
            return described
        }
        return error.localizedDescription
    }
}
