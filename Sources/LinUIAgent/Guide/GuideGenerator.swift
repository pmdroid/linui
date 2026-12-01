import Foundation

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

/// Where a generation is, for a progress line. A later version that splits
/// large pull requests reports one `waitingForAgent` per part.
public enum GuideProgress: Equatable, Sendable {
    case startingAgent
    case waitingForAgent(part: Int, of: Int, attempt: Int)
    case validating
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
/// It only runs while `AgentSettings.isActive` holds, the same opt-in and
/// privacy note as triage. Otherwise it returns `.agentOff` without
/// touching the backend. The backend only answers; nothing here writes to
/// Linear or GitHub, and `GuideInput` carries no tokens.
public struct GuideGenerator: Sendable {
    /// Prompts per generation: the first, plus corrections.
    public var maxAttempts: Int

    private let settings: AgentSettings
    private let backend: (any AgentBackend)?

    public init(settings: AgentSettings, backend: (any AgentBackend)?, maxAttempts: Int = 2) {
        self.settings = settings
        self.backend = backend
        self.maxAttempts = max(1, maxAttempts)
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
        progress: @Sendable (GuideProgress) -> Void = { _ in }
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
        progress(.startingAgent)
        let session: any AgentSession
        do {
            session = try await backend.startSession()
        } catch {
            return .failed(.agent(Self.agentError(error)))
        }
        let index = GuideDiffIndex(files: input.files)
        var prompt = GuidePrompt.prompt(for: input)
        var lastProblems: [GuideProblem] = []
        for attempt in 1 ... maxAttempts {
            if Task.isCancelled {
                return .failed(.agent(.cancelled))
            }
            progress(.waitingForAgent(part: 1, of: 1, attempt: attempt))
            let reply: AgentReply
            do {
                reply = try await session.prompt(prompt)
            } catch AgentError.invalidOutput {
                lastProblems = [.notAnObject]
                prompt = GuidePrompt.correction(lastProblems)
                continue
            } catch {
                return .failed(.agent(Self.agentError(error)))
            }
            progress(.validating)
            do throws(GuideValidationError) {
                guard let structured = reply.structured else {
                    throw GuideValidationError(problems: [.notAnObject])
                }
                return try .ready(GuideValidator.validate(structured, index: index))
            } catch {
                lastProblems = error.problems
                prompt = GuidePrompt.correction(lastProblems)
            }
        }
        return .failed(.invalidGuide(GuideValidationError(problems: lastProblems)))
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
