import Foundation

/// A run in an `AgentRunLog`, for code that isn't on the main actor.
public struct AgentRunRecorder: Sendable {
    public let id: UUID
    let log: AgentRunLog

    public func finish(_ status: AgentRunStatus) async {
        await log.finish(id, status: status)
    }

    public func append(_ entry: AgentTranscript.Entry) async {
        await log.append(entry, in: id)
    }
}

public extension AgentRunLog {
    /// Runs `work` as one run of `job` in `log`, giving it `backend` wrapped
    /// so every session it starts is recorded. Without a log, or while the
    /// log doesn't record, `work` gets `backend` as is.
    ///
    /// `work` runs in its own task, which Stop cancels; `status` turns what
    /// it returns into the run's status.
    nonisolated static func record<Output: Sendable>(
        in log: AgentRunLog?,
        job: AgentJob,
        note: String? = nil,
        backend: any AgentBackend,
        status: @escaping @Sendable (Output) -> AgentRunStatus,
        work: @escaping @Sendable (any AgentBackend) async -> Output
    ) async -> Output {
        guard let log, let recorder = await log.begin(job, backend: backend.kind, note: note) else {
            return await work(backend)
        }
        let recording = RecordingAgentBackend(base: backend, recorder: recorder)
        let task = Task { await work(recording) }
        await log.setCancelHandler({ task.cancel() }, for: recorder.id)
        let output = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        await recorder.finish(status(output))
        return output
    }
}

/// An `AgentBackend` whose sessions report to an `AgentRunLog` run. It
/// starts no session once the run was stopped.
struct RecordingAgentBackend: AgentBackend {
    let base: any AgentBackend
    let recorder: AgentRunRecorder

    var kind: AgentBackendKind {
        base.kind
    }

    func startSession() async throws -> any AgentSession {
        if await recorder.log.isCancelRequested(recorder.id) {
            throw AgentError.cancelled
        }
        let session = try await base.startSession()
        return RecordingAgentSession(base: session, recorder: recorder)
    }

    func shutdown() async {
        await base.shutdown()
    }
}

/// Records each prompt and every event of its reply, in order: events go
/// through one stream that the main actor drains, and a prompt returns only
/// once its events are in the log.
struct RecordingAgentSession: AgentSession {
    let base: any AgentSession
    let recorder: AgentRunRecorder

    var id: String {
        base.id
    }

    func prompt(_ prompt: AgentPrompt) async throws -> AgentReply {
        try await self.prompt(prompt, events: { _ in })
    }

    func prompt(
        _ prompt: AgentPrompt,
        onText: @escaping @Sendable (String) -> Void
    ) async throws -> AgentReply {
        try await self.prompt(prompt, events: { event in
            if case let .message(text) = event {
                onText(text)
            }
        })
    }

    func prompt(
        _ prompt: AgentPrompt,
        events: @escaping @Sendable (AgentSessionEvent) -> Void
    ) async throws -> AgentReply {
        let log = recorder.log
        let id = recorder.id
        let base = base
        await log.promptStarted(prompt, session: base, in: id)
        let (stream, continuation) = AsyncStream.makeStream(of: AgentSessionEvent.self)
        let drain = Task { @MainActor in
            for await event in stream {
                log.record(event, in: id)
            }
        }
        let result: Result<AgentReply, any Error>
        do {
            result = try await .success(base.prompt(prompt, events: { event in
                continuation.yield(event)
                events(event)
            }))
        } catch {
            result = .failure(error)
        }
        continuation.finish()
        await drain.value
        await log.promptEnded(session: base, in: id)
        return try result.get()
    }

    func cancel() async {
        await base.cancel()
    }
}
