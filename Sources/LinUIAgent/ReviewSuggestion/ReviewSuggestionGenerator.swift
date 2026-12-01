import Foundation
import GitHubAPI

/// Why no review suggestion was made although the agent is on.
public enum ReviewSuggestionFailure: Error, Equatable, Sendable {
    /// The agent couldn't answer: not installed, signed out, timed out, cancelled.
    case agent(AgentError)
    /// The reply, and the corrected one, didn't match the schema.
    case invalidSuggestion(ReviewSuggestionValidationError)

    public var message: String {
        switch self {
        case let .agent(error):
            error.errorDescription ?? "The agent couldn't answer."
        case let .invalidSuggestion(error):
            error.errorDescription ?? "The agent's review suggestion wasn't usable."
        }
    }
}

public enum ReviewSuggestionResult: Equatable, Sendable {
    /// Nothing was sent: the agent is off.
    case agentOff(GuideAgentOffReason)
    /// A validated suggestion. Its verdict is nil when the agent had
    /// nothing useful to say.
    case ready(ReviewSuggestion)
    case failed(ReviewSuggestionFailure)
}

/// Makes a review suggestion through an `AgentBackend`, the way
/// `GuideGenerator` makes a Guide: one session, `ReviewSuggestionPrompt`
/// with `ReviewSuggestionSchema.outputSchema`, `ReviewSuggestionValidator`
/// on the reply, and one correction in the same session when it isn't
/// valid. When that fails too the result is `.failed`, never a partial
/// suggestion.
///
/// It runs only while `AgentSettings.isActive` holds (the same opt-in and
/// privacy note as triage and Guides); otherwise it returns `.agentOff`
/// without touching the backend. It only reads: nothing here can submit a
/// review, and the input carries no tokens.
public struct ReviewSuggestionGenerator: Sendable {
    /// Prompts per suggestion: the first, plus corrections.
    public var maxAttempts: Int

    private let settings: AgentSettings
    private let backend: (any AgentBackend)?

    public init(settings: AgentSettings, backend: (any AgentBackend)?, maxAttempts: Int = 2) {
        self.settings = settings
        self.backend = backend
        self.maxAttempts = max(1, maxAttempts)
    }

    public func generate(_ input: ReviewSuggestionInput) async -> ReviewSuggestionResult {
        if let reason = GuideGenerator.agentOffReason(for: settings) {
            return .agentOff(reason)
        }
        guard let backend else {
            return .agentOff(.noBackend)
        }
        let session: any AgentSession
        do {
            session = try await backend.startSession()
        } catch {
            return .failed(.agent(Self.agentError(error)))
        }
        var prompt = ReviewSuggestionPrompt.prompt(for: input)
        var lastProblems: [ReviewSuggestionProblem] = []
        for _ in 1 ... maxAttempts {
            if Task.isCancelled {
                return .failed(.agent(.cancelled))
            }
            let reply: AgentReply
            do {
                reply = try await session.prompt(prompt)
            } catch AgentError.invalidOutput {
                lastProblems = [.notAnObject]
                prompt = ReviewSuggestionPrompt.correction(lastProblems)
                continue
            } catch {
                return .failed(.agent(Self.agentError(error)))
            }
            do throws(ReviewSuggestionValidationError) {
                guard let structured = reply.structured else {
                    throw ReviewSuggestionValidationError(problems: [.notAnObject])
                }
                return try .ready(ReviewSuggestionValidator.validate(structured, diff: input.diff))
            } catch {
                lastProblems = error.problems
                prompt = ReviewSuggestionPrompt.correction(lastProblems)
            }
        }
        return .failed(.invalidSuggestion(ReviewSuggestionValidationError(problems: lastProblems)))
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

/// Where a review pane's suggestion comes from, like `GuideEngine`.
public struct ReviewSuggestionEngine: Sendable {
    public typealias Run = @Sendable (ReviewSuggestionInput, AgentSettings) async -> ReviewSuggestionResult

    /// True for the sample workspace's built-in suggestion.
    public let isSample: Bool
    let offReason: GuideEngine.OffReason
    let run: Run

    public init(isSample: Bool, offReason: @escaping GuideEngine.OffReason, run: @escaping Run) {
        self.isSample = isSample
        self.offReason = offReason
        self.run = run
    }

    /// The sample workspace: `SampleReviewSuggestion` after a short pause,
    /// whatever the agent settings. Nothing leaves the Mac.
    public static func sample(delay: Duration = .milliseconds(300)) -> ReviewSuggestionEngine {
        ReviewSuggestionEngine(isSample: true, offReason: { _ in nil }, run: { input, _ in
            try? await Task.sleep(for: delay)
            guard let suggestion = SampleReviewSuggestion.suggestion(for: input.diff) else {
                return .ready(ReviewSuggestion(verdict: nil, confidence: .low, rationale: "", body: ""))
            }
            return .ready(suggestion)
        })
    }

    /// The agent Settings › Agent selects, through
    /// `ReviewSuggestionGenerator`, on the app's shared backend when there
    /// is one (see `GuideEngine.agent`).
    public static func agent(
        sharedBackend: @escaping @MainActor @Sendable (AgentSettings) -> (any AgentBackend)? = { _ in nil },
        makeBackend: @escaping @Sendable (AgentSettings)
            -> (any AgentBackend)? = { AgentBackends.make(for: $0) }
    ) -> ReviewSuggestionEngine {
        ReviewSuggestionEngine(
            isSample: false,
            offReason: GuideGenerator.agentOffReason(for:)
        ) { input, settings in
            if let reason = GuideGenerator.agentOffReason(for: settings) {
                return .agentOff(reason)
            }
            if let shared = await sharedBackend(settings) {
                return await ReviewSuggestionGenerator(settings: settings, backend: shared).generate(input)
            }
            let backend = makeBackend(settings)
            let result = await ReviewSuggestionGenerator(settings: settings, backend: backend).generate(input)
            await backend?.shutdown()
            return result
        }
    }
}
