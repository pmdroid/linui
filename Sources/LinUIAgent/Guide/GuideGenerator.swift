import Foundation
import GitHubAPI

/// Why the Guide can't use the agent. The Review tab shows `message` and a
/// way to Settings › Agent; nothing is sent anywhere.
public enum GuideAgentOffReason: Equatable, Sendable {
    /// Settings › Agent is off.
    case disabled
    /// The agent is on, but the current `AgentPrivacyNote` wasn't acknowledged.
    case privacyNoteNotAcknowledged
    /// The selected backend can't run in this build.
    case backendUnavailable(AgentBackendKind)
    /// The settings allow the agent, but the app has no backend running.
    case noBackend

    public var message: String {
        switch self {
        case .disabled:
            "The agent is off. Turn it on in Settings › Agent to get a guided review."
        case .privacyNoteNotAcknowledged:
            "The agent is off until you read and accept the privacy note in Settings › Agent."
        case let .backendUnavailable(kind):
            "The agent is off: \(kind.title) isn't available in this version of LinUI."
        case .noBackend:
            "The agent is off. It hasn't started yet."
        }
    }
}

/// Why no Guide was made although the agent is on.
public enum GuideFailure: Error, Equatable, Sendable {
    /// The diff has no files to guide.
    case noFiles
    /// The agent couldn't answer: not installed, signed out, timed out, cancelled.
    case agent(AgentError)
    /// Every reply, including the corrected ones, failed validation.
    case invalidGuide(GuideValidationError)

    public var message: String {
        switch self {
        case .noFiles:
            "This pull request has no changed files to guide."
        case let .agent(error):
            error.errorDescription ?? "The agent couldn't answer."
        case let .invalidGuide(error):
            error.errorDescription ?? "The agent's guide didn't match this pull request."
        }
    }
}

public enum GuideResult: Equatable, Sendable {
    /// Nothing was sent: the agent is off.
    case agentOff(GuideAgentOffReason)
    /// A validated Guide covering every file of the input diff.
    case ready(Guide)
    case failed(GuideFailure)
}

/// Makes a Guide for a pull request through an `AgentBackend`.
///
/// It sends `GuidePrompt.prompt` with `GuideSchema.outputSchema` and checks
/// the reply with `GuideValidator`. A reply that isn't a valid Guide gets one
/// follow-up in the same session listing the problems
/// (`GuidePrompt.correction`); when that fails too, the result is
/// `.failed(.invalidGuide)`. There is never a partial Guide.
///
/// A pull request too large for one prompt is split by `chunking`: each part
/// is its own session and prompt, validated against that part's files, and
/// the parts' Guides are merged by `GuideMerger` into one that covers every
/// file once. When any part fails, the whole generation fails.
///
/// Progress is reported as it goes: the part being asked, and, while the
/// agent streams its reply, the section kind it is writing.
///
/// It only runs while `AgentSettings.isActive` holds, the same opt-in and
/// privacy note as review suggestions. Otherwise it returns `.agentOff` without
/// touching the backend. The backend only answers; nothing here writes to
/// Linear or GitHub, and `GuideInput` carries no tokens.
public struct GuideGenerator: Sendable {
    /// Prompts per part: the first, plus corrections.
    public var maxAttempts: Int
    public var chunking: GuideChunking

    private let settings: AgentSettings
    private let backend: (any AgentBackend)?
    private let runs: AgentRunLog?

    /// - Parameter runs: where each generation is recorded as a run for the
    ///   Agent sessions panel, which can also stop it. Nil records nothing.
    public init(
        settings: AgentSettings,
        backend: (any AgentBackend)?,
        maxAttempts: Int = 2,
        chunking: GuideChunking = .standard,
        runs: AgentRunLog? = nil
    ) {
        self.settings = settings
        self.backend = backend
        self.maxAttempts = max(1, maxAttempts)
        self.chunking = chunking
        self.runs = runs
    }

    /// Why `settings` keep the agent off, or nil when it may run.
    public static func agentOffReason(for settings: AgentSettings) -> GuideAgentOffReason? {
        if !settings.isEnabled {
            return .disabled
        }
        if !settings.hasAcknowledgedPrivacyNote {
            return .privacyNoteNotAcknowledged
        }
        if !settings.backend.isAvailable {
            return .backendUnavailable(settings.backend)
        }
        return settings.isActive ? nil : .disabled
    }

    /// Whether `generate` would call the agent.
    public var isAgentOn: Bool {
        Self.agentOffReason(for: settings) == nil && backend != nil
    }

    public func generate(
        _ input: GuideInput,
        progress: @escaping @Sendable (GuideProgress) -> Void = { _ in }
    ) async -> GuideResult {
        if let reason = Self.agentOffReason(for: settings) {
            return .agentOff(reason)
        }
        guard let backend else {
            return .agentOff(.noBackend)
        }
        guard !input.files.isEmpty else {
            return .failed(.noFiles)
        }
        return await AgentRunLog.record(
            in: runs,
            job: .guide(input.diff.ref.key),
            note: input.steering,
            backend: backend,
            status: { $0.runStatus },
            work: { backend in await generateParts(input, backend: backend, progress: progress) }
        )
    }

    private func generateParts(
        _ input: GuideInput,
        backend: any AgentBackend,
        progress: @escaping @Sendable (GuideProgress) -> Void
    ) async -> GuideResult {
        progress(.startingAgent)
        let parts = chunking.parts(input.files)
        if parts.count > 1 {
            progress(.splitting(files: input.files.count, parts: parts.count))
        }
        var guides: [Guide] = []
        for (offset, files) in parts.enumerated() {
            let part = GuidePart(number: offset + 1, count: parts.count, totalFiles: input.files.count)
            switch await generatePart(input, files: files, part: part, backend: backend, progress: progress) {
            case let .success(guide):
                guides.append(guide)
            case let .failure(failure):
                return .failed(failure)
            }
        }
        guard guides.count > 1 else {
            return guides.first.map(GuideResult.ready) ?? .failed(.noFiles)
        }
        progress(.merging(parts: guides.count))
        let merged = GuideMerger.merge(guides)
        let problems = GuideMerger.coverageProblems(of: merged, index: GuideDiffIndex(files: input.files))
        guard problems.isEmpty else {
            return .failed(.invalidGuide(GuideValidationError(problems: problems)))
        }
        return .ready(merged)
    }

    /// One part: its own session, the prompt for its files, and corrections
    /// until a reply validates against those files.
    private func generatePart(
        _ input: GuideInput,
        files: [PullRequestFileDiff],
        part: GuidePart,
        backend: any AgentBackend,
        progress: @escaping @Sendable (GuideProgress) -> Void
    ) async -> Result<Guide, GuideFailure> {
        let session: any AgentSession
        do {
            session = try await backend.startSession()
        } catch {
            return .failure(.agent(Self.agentError(error)))
        }
        let index = GuideDiffIndex(files: files)
        var prompt = GuidePrompt.prompt(for: input, files: files, part: part.count > 1 ? part : nil)
        var lastProblems: [GuideProblem] = []
        for attempt in 1 ... maxAttempts {
            if Task.isCancelled {
                return .failure(.agent(.cancelled))
            }
            progress(.waitingForAgent(part: part.number, of: part.count, attempt: attempt))
            let writing = GuideWritingReporter(part: part.number, of: part.count, progress: progress)
            let reply: AgentReply
            do {
                reply = try await session.prompt(prompt, onText: { writing.receive($0) })
            } catch AgentError.invalidOutput {
                lastProblems = [.notAnObject]
                prompt = GuidePrompt.correction(lastProblems)
                continue
            } catch {
                return .failure(.agent(Self.agentError(error)))
            }
            progress(.validating)
            do throws(GuideValidationError) {
                guard let structured = reply.structured else {
                    throw GuideValidationError(problems: [.notAnObject])
                }
                return try .success(GuideValidator.validate(structured, index: index))
            } catch {
                lastProblems = error.problems
                prompt = GuidePrompt.correction(lastProblems)
            }
        }
        return .failure(.invalidGuide(GuideValidationError(problems: lastProblems)))
    }

    private static func agentError(_ error: any Error) -> AgentError {
        if let agentError = error as? AgentError {
            return agentError
        }
        if error is CancellationError {
            return .cancelled
        }
        return .unavailable(error.localizedDescription)
    }
}
