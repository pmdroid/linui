import Foundation
import Observation

/// The Linear agent sessions of one workspace, kept fresh by polling.
///
/// It lists the workspace's newest sessions, loads the selected session's
/// timeline and plan, and posts replies into a session's thread. The list
/// starts from the cache, so the overview has rows before the first refresh.
///
/// Polling is adaptive (`LinearAgentSessionPolling`): every few seconds
/// while the overview is open and an agent is running, every few minutes when
/// the app is inactive and the overview is closed. While LinUI is active, it
/// also polls every 20 seconds to keep the title-bar count current.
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
    private var history: [LinearAgentSession] = []
    private var historyLoadedAt: Date?
    private var overviewLoadedAt: Date?
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var retryAt: Date?
    @ObservationIgnored private var loadingDetailIDs: Set<String> = []
    /// Loaded timelines by session ID.
    public private(set) var details: [String: LinearAgentSessionDetail] = [:]
    public private(set) var selectedID: String?
    public private(set) var isOverviewVisible = false
    public private(set) var isRefreshing = false
    public private(set) var lastRefreshedAt: Date?
    /// The last refresh's error, cleared by the next one that works.
    public private(set) var errorMessage: String?
    public private(set) var replyStatus: ReplyStatus = .idle
    private var replySessionID: String?
    public private(set) var sentMessages: [String: [LinearAgentActivity]] = [:]
    /// The signed-in Linear user, for the Mine filter.
    public var viewerID: String?

    @ObservationIgnored private let loadsOverview: Bool
    @ObservationIgnored private let fetcher: any LinearAgentSessionFetching
    @ObservationIgnored private let replies: (any CommentCreating)?
    @ObservationIgnored private let cache: any LinearAgentSessionCaching
    @ObservationIgnored private let clock: any PollClock
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var restored = false
    @ObservationIgnored private var isAppActive = false
    /// The last refresh's error, for the rate-limit backoff.
    @ObservationIgnored private var lastError: (any Error)?

    /// - Parameters:
    ///   - replies: posts replies with `commentCreate`. Nil turns replies off.
    public init(
        fetcher: any LinearAgentSessionFetching,
        replies: (any CommentCreating)?,
        cache: any LinearAgentSessionCaching = InMemoryLinearAgentSessionCache(),
        viewerID: String? = nil,
        loadsOverview: Bool = false,
        clock: any PollClock = SystemPollClock()
    ) {
        self.fetcher = fetcher
        self.replies = replies
        self.cache = cache
        self.viewerID = viewerID
        self.clock = clock
        self.loadsOverview = loadsOverview
    }

    /// Restores the cached list and starts polling. Calling it again restarts
    /// the poll with an immediate refresh.
    public func start() {
        restartPolling()
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
        historyTask?.cancel()
    }

    public var runningCount: Int {
        LinearAgentSessionList.runningCount(sessions)
    }

    public var awaitingInputCount: Int {
        LinearAgentSessionList.awaitingInputCount(sessions, viewerID: viewerID)
    }

    public var selectedSession: LinearAgentSession? {
        selectedID.flatMap(session(id:))
    }

    public var selectedDetail: LinearAgentSessionDetail? {
        selectedID.flatMap { details[$0] }
    }

    public func session(id: String) -> LinearAgentSession? {
        let listed = sessions.first { $0.id == id } ?? history.first { $0.id == id }
        let loaded = details[id]?.session
        if let listed, loaded == nil || listed.updatedAt > (loaded?.updatedAt ?? .distantPast) {
            return listed
        }
        return loaded
    }

    public func sessions(forIssueID issueID: String) -> [LinearAgentSession] {
        let known = (sessions + history + details.values.map(\.session)).filter { $0.issue?.id == issueID }
        var seen = Set<String>()
        return known.filter { seen.insert($0.id).inserted }
            .compactMap { session(id: $0.id) }
            .sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }

    public func loadHistory() async {
        await restoreIfNeeded()
        if let historyTask {
            await historyTask.value
            return
        }
        guard !isBackingOff, historyLoadedAt.map({ clock.now.timeIntervalSince($0) >= 300 }) ?? true
        else { return }
        let task = Task { await refreshHistory() }
        historyTask = task
        await task.value
        historyTask = nil
    }

    private func refreshHistory() async {
        do {
            let fresh = try await fetcher.fetchSessionHistory()
            try Task.checkCancellation()
            history = LinearAgentSessionList.merged(fresh: fresh + history, limit: 200)
            historyLoadedAt = clock.now
            await saveCache()
        } catch {
            record(error)
        }
    }

    public func pollIssueSession(id: String) async {
        var changedAt = clock.now
        var previous = details[id]
        while !Task.isCancelled {
            await refreshDetail(id: id)
            let current = details[id]
            if current != previous {
                previous = current
                changedAt = clock.now
            }
            let delay = IssueAgentSessions.pollDelay(
                session: session(id: id),
                unchangedFor: clock.now.timeIntervalSince(changedAt)
            )
            guard let delay else { return }
            let nextPoll = max(clock.now.addingTimeInterval(delay), retryAt ?? .distantPast)
            do {
                try await clock.sleep(until: nextPoll)
            } catch {
                return
            }
        }
    }

    private var isBackingOff: Bool {
        (retryAt ?? .distantPast) > clock.now
    }

    private func saveCache() async {
        await cache.save(LinearAgentSessionList.merged(fresh: sessions + history, limit: 200))
    }

    /// Shows a session's timeline, loading it now.
    public func select(_ id: String?) {
        guard id != selectedID else {
            return
        }
        selectedID = id
        if replyStatus != .sending {
            replyStatus = .idle
        }
        if isOverviewVisible {
            restartPolling()
        }
    }

    /// The overview polls fast while it is on screen. Opening it refreshes at once.
    public func setOverviewVisible(_ visible: Bool) {
        guard visible != isOverviewVisible else {
            return
        }
        isOverviewVisible = visible
        if visible || pollTask != nil {
            restartPolling()
        }
    }

    public func replyStatus(for sessionID: String) -> ReplyStatus {
        sessionID == replySessionID ? replyStatus : .idle
    }

    /// Why the reply box is off for `session`, or nil when it can post.
    public func replyUnavailableReason(for session: LinearAgentSession) -> String? {
        if session.issue == nil || session.threadCommentID == nil {
            return "This session has no comment thread to reply in. Open it in Linear."
        }
        if session.issueStatus == .stopping {
            return "This session is stopping. Wait for it to settle before replying."
        }
        if replies == nil {
            return "Replies are off in this workspace."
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
        replySessionID = sessionID
        guard !isBackingOff else {
            replyStatus = .failed("Linear’s rate limit was reached. Try again shortly.")
            return false
        }
        guard let target = session(id: sessionID) else {
            replyStatus = .failed("Session not found.")
            return false
        }
        guard replyUnavailableReason(for: target) == nil,
              let replies, let issueID = target.issue?.id, let parentID = target.threadCommentID
        else {
            replyStatus = .failed(replyUnavailableReason(for: target) ?? "Replies are off.")
            return false
        }
        replyStatus = .sending
        do {
            let comment = try await replies.createComment(NewComment(
                id: UUID().uuidString.lowercased(),
                issueID: issueID,
                parentID: parentID,
                body: body
            ))
            sentMessages[sessionID, default: []].append(LinearAgentActivity(
                id: comment.id,
                createdAt: comment.createdAt,
                content: .prompt(comment.body),
                author: comment.author,
                sourceCommentID: comment.id
            ))
        } catch {
            if error is RateLimitedError {
                record(error)
            }
            replyStatus = .failed(Self.message(for: error))
            return false
        }
        await refreshDetail(id: sessionID, afterReply: true)
        replyStatus = .idle
        return true
    }

    /// Fetches the list and the selected session's timeline once.
    public func refresh(includeSelected: Bool = true) async {
        await restoreIfNeeded()
        guard !isBackingOff else { return }
        lastError = nil
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            try await refreshSessions()
            try Task.checkCancellation()
            lastRefreshedAt = clock.now
            errorMessage = nil
            await saveCache()
        } catch {
            record(error)
        }
        if includeSelected, let selectedID {
            await refreshDetail(id: selectedID)
        }
    }

    private func refreshSessions() async throws {
        if loadsOverview {
            let includeHistory = overviewLoadedAt.map { clock.now.timeIntervalSince($0) >= 300 } ?? true
            let fresh = try await fetcher.fetchOverviewSessions(includeHistory: includeHistory)
            try Task.checkCancellation()
            if includeHistory {
                overviewLoadedAt = clock.now
                sessions = fresh
            } else {
                sessions = LinearAgentSessionList.merged(fresh: sessions + fresh, limit: Int.max)
            }
        } else {
            let fresh = try await fetcher.fetchSessions(limit: Self.listLimit)
            try Task.checkCancellation()
            history = LinearAgentSessionList.merged(fresh: sessions + history, limit: 200)
            sessions = LinearAgentSessionList.merged(fresh: fresh, limit: Self.listLimit)
        }
    }

    /// Fetches one session's timeline and plan.
    public func refreshDetail(id: String) async {
        await refreshDetail(id: id, afterReply: false)
    }

    private func refreshDetail(id: String, afterReply: Bool) async {
        guard !Task.isCancelled, !isBackingOff else { return }
        if !afterReply {
            guard loadingDetailIDs.insert(id).inserted else { return }
        }
        defer {
            if !afterReply {
                loadingDetailIDs.remove(id)
            }
        }
        do {
            let detail = try await fetcher.fetchSession(id: id)
            try Task.checkCancellation()
            guard details[id]?.session.updatedAt ?? .distantPast <= detail.session.updatedAt else { return }
            details[id] = detail
            let confirmed = Set(detail.threadMessages.map(\.id) + detail.activities
                .compactMap(\.sourceCommentID))
            sentMessages[id]?.removeAll { confirmed.contains($0.id) }
            if let index = sessions.firstIndex(where: { $0.id == id }) {
                sessions[index] = detail.session
            } else if selectedID == id {
                sessions = LinearAgentSessionList.merged(
                    fresh: sessions + [detail.session],
                    limit: loadsOverview ? Int.max : Self.listLimit + 1
                )
            }
        } catch {
            record(error)
        }
    }

    private func record(_ error: any Error) {
        // A cancelled request is a restarted poll, not a failure.
        if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
            return
        }
        lastError = error
        if let delay = (error as? RateLimitedError)?.retryAfter {
            retryAt = max(retryAt ?? .distantPast, clock.now.addingTimeInterval(delay))
        }
        errorMessage = Self.message(for: error)
    }

    private func restoreIfNeeded() async {
        guard !restored else {
            return
        }
        restored = true
        if sessions.isEmpty, let cached = await cache.load() {
            history = cached
            sessions = loadsOverview ? cached : Array(cached.prefix(Self.listLimit))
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

extension LinearAgentSessionsStore {
    public func setAppActive(_ active: Bool) {
        guard isAppActive != active else { return }
        isAppActive = active
        if pollTask != nil, !isOverviewVisible {
            restartPolling()
        }
    }

    /// When to poll next: the adaptive interval, or later during a
    /// rate-limit backoff.
    func nextDelay(after error: (any Error)?) -> Duration {
        let interval: Duration = if isAppActive, !isOverviewVisible {
            .seconds(20)
        } else {
            LinearAgentSessionPolling.interval(
                overviewVisible: isOverviewVisible,
                anyRunning: runningCount > 0
            )
        }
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
        await refresh(includeSelected: isOverviewVisible)
        let interval = Double(nextDelay(after: lastError).components.seconds)
        return max(interval, retryAt?.timeIntervalSince(clock.now) ?? 0)
    }
}
