import Foundation
import Observation

/// Whatever owns an agent job and can run it again: the Review tab's Guide,
/// the review suggestion, triage. The Agent sessions panel's Retry and
/// steering field go to it.
@MainActor
public protocol AgentRunHandling: AnyObject {
    /// Runs the job again, as Regenerate does.
    func retryAgentRun()
    /// Whether `steerAgentRun(_:)` does anything.
    var acceptsAgentSteering: Bool { get }
    /// Runs the job again with the user's note added to the prompt, and
    /// replaces its result the way Regenerate does. Never writes to Linear
    /// or GitHub.
    func steerAgentRun(_ note: String)
}

/// The local agent runs of this LinUI session, newest first, for the Agent
/// sessions panel's Local agent tab.
///
/// Callers wrap a job in `AgentRunLog.record(in:job:…)`. The run then gets
/// every prompt and session event of the backend it was given, live, and
/// ends done, failed or stopped. `cancel(_:)` stops it: it sends
/// `session/cancel` for the prompt in flight, cancels the job's task and
/// refuses new sessions for it, so the generator doesn't keep going.
///
/// Nothing is recorded while `isRecording` is off (the agent off, or its
/// privacy note not acknowledged). The last `savedLimit` finished runs are
/// saved per Linear user through `store`, redacted by `AgentLogRedaction`
/// unless `keepsDiffs` is on, and read back after a relaunch.
@MainActor
@Observable
public final class AgentRunLog {
    /// Runs kept in memory.
    public static let memoryLimit = 40
    /// Finished runs saved to disk.
    public static let savedLimit = 20

    public private(set) var runs: [AgentRun] = []
    public private(set) var isRecording = false
    public private(set) var keepsDiffs = false
    /// The run the panel shows. A Retry or steering note moves it to the
    /// run that follows.
    public var selectedRunID: UUID?

    @ObservationIgnored private let store: (any AgentRunStore)?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var userID: String?
    @ObservationIgnored private var cancelHandlers: [UUID: @Sendable () -> Void] = [:]
    @ObservationIgnored private var liveSessions: [UUID: [String: any AgentSession]] = [:]
    @ObservationIgnored private var cancelRequested: Set<UUID> = []
    @ObservationIgnored private var handlers: [AgentJob.Target: WeakHandler] = [:]
    /// The job whose next run becomes `selectedRunID`.
    @ObservationIgnored private var followedTarget: AgentJob.Target?

    /// - Parameter store: where finished runs are saved per user. Nil keeps
    ///   them in memory only.
    public init(store: (any AgentRunStore)? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    /// Runs still going.
    public var runningCount: Int {
        runs.count { $0.status.isRunning }
    }

    public var selectedRun: AgentRun? {
        selectedRunID.flatMap(run) ?? runs.first
    }

    public func run(_ id: UUID) -> AgentRun? {
        runs.first { $0.id == id }
    }

    // MARK: Settings and account

    /// Follows Settings › Agent. Turning recording off stops every run and
    /// clears the list; turning it on shows the saved runs again.
    public func configure(isRecording recording: Bool, keepsDiffs keep: Bool) {
        let keepChanged = keep != keepsDiffs
        keepsDiffs = keep
        guard recording != isRecording else {
            if keepChanged {
                save()
            }
            return
        }
        isRecording = recording
        if recording {
            runs = loadSaved()
        } else {
            stopAll()
            runs = []
            selectedRunID = nil
        }
    }

    /// Ties the log to a Linear user; another user gets their own saved runs.
    public func claim(userID newUserID: String) {
        guard newUserID != userID else {
            return
        }
        // Runs started before the account loaded belong to it; another
        // user's are stopped and put away.
        var current: [AgentRun] = []
        if userID == nil {
            current = runs
        } else {
            stopAll()
            selectedRunID = nil
        }
        userID = newUserID
        runs = isRecording ? current + loadSaved() : []
    }

    /// After sign-out, which already deleted the saved runs.
    public func reset() {
        stopAll()
        userID = nil
        runs = []
        selectedRunID = nil
    }

    // MARK: Recording

    /// Starts a run, or returns nil while recording is off.
    /// - Parameter note: the steering note it runs with, shown first.
    public func begin(_ job: AgentJob, backend: AgentBackendKind, note: String? = nil) -> AgentRunRecorder? {
        guard isRecording else {
            return nil
        }
        var run = AgentRun(job: job, backend: backend, startedAt: now())
        if let note, !note.isEmpty {
            run.transcript.append(.steering(note))
        }
        runs.insert(run, at: 0)
        trim()
        if followedTarget == job.target {
            followedTarget = nil
            selectedRunID = run.id
        }
        return AgentRunRecorder(id: run.id, log: self)
    }

    public func record(_ event: AgentSessionEvent, in id: UUID) {
        update(id) { $0.transcript.apply(event) }
    }

    public func append(_ entry: AgentTranscript.Entry, in id: UUID) {
        update(id) { $0.transcript.append(entry) }
    }

    func promptStarted(_ prompt: AgentPrompt, session: any AgentSession, in id: UUID) {
        liveSessions[id, default: [:]][session.id] = session
        append(.prompt(AgentPromptRecord(prompt)), in: id)
    }

    func promptEnded(session: any AgentSession, in id: UUID) {
        liveSessions[id]?[session.id] = nil
    }

    func setCancelHandler(_ handler: @escaping @Sendable () -> Void, for id: UUID) {
        if cancelRequested.contains(id) {
            handler()
        } else {
            cancelHandlers[id] = handler
        }
    }

    public func isCancelRequested(_ id: UUID) -> Bool {
        cancelRequested.contains(id)
    }

    /// Ends a run. A run the user stopped ends as stopped whatever the job
    /// returned.
    public func finish(_ id: UUID, status: AgentRunStatus) {
        let ended = cancelRequested.contains(id) ? .cancelled : status
        update(id) { run in
            guard run.status.isRunning else {
                return
            }
            run.status = ended
            run.endedAt = now()
            switch ended {
            case let .failed(message):
                run.transcript.append(.notice("Failed: \(message)"))
            case .cancelled:
                run.transcript.append(.notice("Stopped."))
            case .running, .done:
                break
            }
        }
        cancelHandlers[id] = nil
        liveSessions[id] = nil
        cancelRequested.remove(id)
        save()
    }

    // MARK: Controls

    /// Stop: `session/cancel` for the prompt in flight, and the job's task
    /// is cancelled so it starts nothing else.
    public func cancel(_ id: UUID) {
        guard run(id)?.status.isRunning == true, !cancelRequested.contains(id) else {
            return
        }
        cancelRequested.insert(id)
        cancelHandlers.removeValue(forKey: id)?()
        for session in liveSessions[id, default: [:]].values {
            Task { await session.cancel() }
        }
    }

    /// Makes `handler` the one Retry and steering use for `target`'s runs,
    /// as long as it lives.
    public func register(_ handler: any AgentRunHandling, for target: AgentJob.Target) {
        handlers[target] = WeakHandler(handler: handler)
    }

    public func canRetry(_ id: UUID) -> Bool {
        run(id).flatMap { handler(for: $0.job.target) } != nil
    }

    public func canSteer(_ id: UUID) -> Bool {
        run(id).flatMap { handler(for: $0.job.target) }?.acceptsAgentSteering == true
    }

    /// Runs the job again; its new run becomes the selected one.
    public func retry(_ id: UUID) {
        guard let target = run(id)?.job.target, let handler = handler(for: target) else {
            return
        }
        followedTarget = target
        handler.retryAgentRun()
    }

    /// Runs the job again with `note`. A run still going is stopped first by
    /// its owner, as Regenerate does.
    public func steer(_ id: UUID, note: String) {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty, let target = run(id)?.job.target, let handler = handler(for: target),
              handler.acceptsAgentSteering
        else {
            return
        }
        followedTarget = target
        handler.steerAgentRun(note)
    }

    // MARK: Private

    private func handler(for target: AgentJob.Target) -> (any AgentRunHandling)? {
        guard let handler = handlers[target]?.handler else {
            handlers[target] = nil
            return nil
        }
        return handler
    }

    private func update(_ id: UUID, _ change: (inout AgentRun) -> Void) {
        guard let index = runs.firstIndex(where: { $0.id == id }) else {
            return
        }
        change(&runs[index])
    }

    /// Drops the oldest finished runs beyond `memoryLimit`.
    private func trim() {
        while runs.count > Self.memoryLimit,
              let index = runs.lastIndex(where: { !$0.status.isRunning })
        {
            runs.remove(at: index)
        }
    }

    private func stopAll() {
        for run in runs where run.status.isRunning {
            cancel(run.id)
        }
        cancelHandlers = [:]
        liveSessions = [:]
        cancelRequested = []
        followedTarget = nil
    }

    private func loadSaved() -> [AgentRun] {
        guard let store, let userID else {
            return []
        }
        // A run saved while it still ran (LinUI quit) can't be going now.
        return store.load(userID: userID).map { run in
            guard run.status.isRunning else {
                return run
            }
            var stopped = run
            stopped.status = .cancelled
            stopped.endedAt = stopped.endedAt ?? stopped.startedAt
            return stopped
        }
    }

    private func save() {
        guard isRecording, let store, let userID else {
            return
        }
        let finished = runs.filter { !$0.status.isRunning }.prefix(Self.savedLimit).map { run in
            var saved = run
            if !keepsDiffs {
                saved.transcript = AgentLogRedaction.redact(run.transcript)
            }
            return saved
        }
        store.save(Array(finished), userID: userID)
    }

    private struct WeakHandler {
        weak var handler: (any AgentRunHandling)?
    }
}
