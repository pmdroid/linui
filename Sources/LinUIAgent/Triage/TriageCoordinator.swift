import Foundation
import LinUICore
import Observation

/// A suggested write the user has picked and must confirm.
public struct TriageConfirmation: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var itemID: String
    public var action: TriageAction
    public var title: String
    public var message: String
    /// The confirm button's label.
    public var confirmTitle: String

    /// True when applying hides the row (archive, snooze), so the window
    /// should move its selection first.
    public var removesRow: Bool {
        switch action {
        case .archive, .snooze: true
        default: false
        }
    }
}

/// What picking a suggested action did.
public enum TriageStep: Equatable, Sendable {
    /// A write: nothing happens until `confirm()`.
    case needsConfirmation(TriageConfirmation)
    /// The reply draft is in the composer; nothing was sent.
    case filledReply(ReplyTarget)
    case opened(URL)
    /// The row or what the action needs is gone.
    case unavailable
}

/// Inbox triage: after every poll it sends new, unmuted, unread rows with
/// compact issue context to the agent backend, and keeps the suggestions it
/// returns per row.
///
/// The agent never writes. Nothing here acts on a suggestion by itself: the
/// user picks an action (`choose`), writes wait for `confirm()`, and only
/// then go through the same `InboxController` calls as the toolbar. A reply
/// suggestion only fills the composer.
///
/// Failures are quiet: the rows get a per-row "triage unavailable" and
/// `status` explains why, then triage waits `TriagePlanner.failureBackoff`
/// before trying again. The inbox itself never depends on it.
@MainActor
@Observable
public final class TriageCoordinator {
    public enum Status: Equatable, Sendable {
        case idle
        case running(count: Int)
        case failed(message: String)
    }

    public enum ItemState: Equatable, Sendable {
        case pending
        case suggested(TriageSuggestion)
        case unavailable(String)
    }

    /// Who answers, for the banner: "Codex", "Sample agent".
    public private(set) var agentName: String
    public private(set) var status: Status = .idle
    /// The write waiting for the user's yes or no.
    public internal(set) var confirmation: TriageConfirmation?
    /// The outcome of the last confirmed "Assign to me".
    public internal(set) var notice: String?
    /// The user this inbox belongs to. Triage waits for it, so results are
    /// never saved under the wrong account.
    public private(set) var viewerID: String?

    var records: [String: TriageRecord] = [:]
    private var pending: Set<String> = []
    var unavailable: [String: String] = [:]

    /// Cached issue detail for the prompt context: the offline cache or the
    /// sample issues. Nothing is fetched just for the agent.
    @ObservationIgnored public var issueDetails: @MainActor (String) -> IssueDetail? = { _ in nil }
    /// The open window's issue store, asked before `issueDetails`.
    @ObservationIgnored public var windowIssueDetails: (@MainActor (String) -> IssueDetail?)?
    /// Settings › Agent's "What I care about right now", read for every
    /// prompt, so a saved change reaches the next one.
    @ObservationIgnored public var triagePreferences: @MainActor () -> String = { "" }
    /// Learns from confirmed actions on Ignore suggestions and offers the
    /// rule behind Hide similar. Nil leaves both off.
    @ObservationIgnored public var ruleSuggestions: MuteRuleSuggester?
    /// Where each triage pass is recorded for the Agent sessions panel,
    /// whose Retry runs `retry()`. Nil records nothing.
    @ObservationIgnored public var runs: AgentRunLog? {
        didSet {
            runs?.register(self, for: AgentJob.Target(kind: .triage))
        }
    }

    @ObservationIgnored private var backend: (any AgentBackend)?
    @ObservationIgnored let inbox: InboxController
    @ObservationIgnored let assigner: (any IssueAssigning)?
    @ObservationIgnored private let memory: TriageMemory
    @ObservationIgnored private let planner: TriagePlanner
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var backoffUntil: Date?

    public init(
        inbox: InboxController,
        backend: (any AgentBackend)?,
        agentName: String,
        assigner: (any IssueAssigning)? = nil,
        memory: TriageMemory = TriageMemory(defaults: nil),
        planner: TriagePlanner = TriagePlanner(),
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.inbox = inbox
        self.backend = backend
        self.agentName = agentName
        self.assigner = assigner
        self.memory = memory
        self.planner = planner
        self.now = now
        self.sleep = sleep
    }

    /// True while a backend is configured. Off hides every triage control.
    public var isEnabled: Bool {
        backend != nil
    }

    // MARK: Rows

    public func state(for id: String) -> ItemState? {
        guard isEnabled else {
            return nil
        }
        if let suggestion = records[id]?.suggestion {
            return .suggested(suggestion)
        }
        if pending.contains(id) {
            return .pending
        }
        return unavailable[id].map(ItemState.unavailable)
    }

    public func suggestion(for id: String) -> TriageSuggestion? {
        // Rows a rule mutes or hides (a muted or hidden project) get no suggestion.
        guard isEnabled, !inbox.ruleOutcome.isQuiet(id) else {
            return nil
        }
        return records[id]?.suggestion
    }

    /// Suggestions on rows that ask for attention: not in a muted project.
    public var suggestionCount: Int {
        guard isEnabled else {
            return 0
        }
        return inbox.attentionItems.count { records[$0.id]?.suggestion != nil }
    }

    // MARK: Running

    /// Ties results to `userID` and loads what triage remembered for them.
    public func claim(viewerID userID: String) {
        guard viewerID != userID else {
            return
        }
        viewerID = userID
        records = memory.load(userID: userID)
        inboxDidChange()
    }

    /// Swaps the backend after a settings change. The old one is shut down
    /// and a running prompt is abandoned.
    public func setBackend(_ newBackend: (any AgentBackend)?, agentName: String) {
        generation += 1
        run?.cancel()
        run = nil
        if let old = backend {
            Task { await old.shutdown() }
        }
        backend = newBackend
        self.agentName = agentName
        pending = []
        unavailable = [:]
        backoffUntil = nil
        status = .idle
        confirmation = nil
        inboxDidChange()
    }

    /// Call after every poll and rule change. Starts a run for rows that need one.
    public func inboxDidChange() {
        let current = Set(inbox.items.map(\.id))
        let stale = records.keys.filter { !current.contains($0) }
        if !stale.isEmpty {
            for id in stale {
                records[id] = nil
            }
            save()
        }
        unavailable = unavailable.filter { current.contains($0.key) }
        startIfNeeded()
    }

    /// Tries again now, ignoring the failure backoff. For the banner's Retry.
    public func retry() {
        backoffUntil = nil
        unavailable = [:]
        if case .failed = status {
            status = .idle
        }
        startIfNeeded()
    }

    /// Waits for the running triage, including runs it starts for rows that
    /// arrived meanwhile. For tests and background refreshes.
    public func waitUntilIdle() async {
        while let run {
            await run.value
        }
    }

    public func shutdown() {
        setBackend(nil, agentName: agentName)
    }

    private func startIfNeeded() {
        guard run == nil, let backend, viewerID != nil else {
            return
        }
        if let backoffUntil, backoffUntil > now() {
            return
        }
        let rows = planner.candidates(
            in: inbox.items,
            hidden: inbox.ruleOutcome.quietIDs,
            seen: records.mapValues(\.revision)
        )
        guard !rows.isEmpty else {
            return
        }
        pending = Set(rows.map(\.id))
        status = .running(count: rows.count)
        let generation = generation
        let job = AgentJob.triage(notifications: rows.count)
        run = Task {
            _ = await AgentRunLog.record(
                in: runs,
                job: job,
                backend: backend,
                status: { $0 },
                work: { backend in await self.perform(rows, backend: backend, generation: generation) }
            )
            guard generation == self.generation else {
                return
            }
            run = nil
            startIfNeeded()
        }
    }

    /// Triages `rows` in batches on one session, and says how the run ended.
    private func perform(
        _ rows: [InboxItem],
        backend: any AgentBackend,
        generation: Int
    ) async -> AgentRunStatus {
        let session: any AgentSession
        do {
            session = try await backend.startSession()
        } catch {
            fail(rows.map(\.id), error, generation: generation)
            return Self.runStatus(for: error)
        }
        let batches = planner.batches(rows.map(\.id))
        for (index, batch) in batches.enumerated() {
            if index > 0 {
                try? await sleep(planner.batchSpacing)
            }
            guard generation == self.generation else {
                return .cancelled
            }
            if Task.isCancelled {
                // Stopped from the Agent sessions panel.
                fail(batches[index...].flatMap(\.self), AgentError.cancelled, generation: generation)
                return .cancelled
            }
            let requests = batch.compactMap(request(for:))
            pending.subtract(Set(batch).subtracting(requests.map(\.item.id)))
            guard !requests.isEmpty else {
                continue
            }
            do {
                let prompt = TriagePrompt.prompt(for: requests, preferences: triagePreferences())
                let reply = try await session.prompt(prompt)
                guard generation == self.generation else {
                    return .cancelled
                }
                record(reply, for: requests)
            } catch {
                fail(batches[index...].flatMap(\.self), error, generation: generation)
                return Self.runStatus(for: error)
            }
        }
        if generation == self.generation {
            status = .idle
        }
        return .done
    }

    private static func runStatus(for error: any Error) -> AgentRunStatus {
        if case AgentError.cancelled = error {
            return .cancelled
        }
        return error is CancellationError ? .cancelled : .failed(message(for: error))
    }

    /// The row as it is now, if it still needs triage: a row read, archived
    /// or muted while earlier batches ran is left out.
    private func request(for id: String) -> TriageRequest? {
        guard let item = inbox.item(id: id), item.isUnread, !inbox.ruleOutcome.isQuiet(id) else {
            return nil
        }
        return TriageRequest(item: item, issue: item.issueID.flatMap(cachedIssue), viewerID: viewerID)
    }

    /// The issue's detail from the open window's store, else the offline
    /// cache. Guide summaries use it to find a row's linked pull request.
    public func cachedIssue(_ id: String) -> IssueDetail? {
        windowIssueDetails?(id) ?? issueDetails(id)
    }

    private func record(_ reply: AgentReply, for requests: [TriageRequest]) {
        let decoded = reply.structured.map { TriageSchema.decode($0, for: requests) } ?? [:]
        for request in requests {
            let id = request.item.id
            pending.remove(id)
            // Recorded either way, so the same revision isn't sent again.
            records[id] = TriageRecord(revision: request.item.revision, suggestion: decoded[id])
            unavailable[id] = decoded[id] == nil ? Self.noAnswer : nil
        }
        save()
    }

    private func fail(_ ids: [String], _ error: any Error, generation: Int) {
        guard generation == self.generation else {
            return
        }
        let message = Self.message(for: error)
        for id in ids {
            unavailable[id] = message
        }
        pending = []
        backoffUntil = now().addingTimeInterval(planner.failureBackoff.seconds)
        status = .failed(message: message)
    }

    func save() {
        memory.save(records, userID: viewerID)
    }

    static let noAnswer = "The agent gave no usable answer for this notification."

    static func message(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return "The agent couldn't triage these notifications."
    }
}

extension Duration {
    var seconds: TimeInterval {
        let parts = components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
