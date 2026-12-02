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
    /// A validated suggestion.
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
/// privacy note as Guides); otherwise it returns `.agentOff`
/// without touching the backend. It only reads: nothing here can submit a
/// review, and the input carries no tokens.
public struct ReviewSuggestionGenerator: Sendable {
    /// Prompts per suggestion: the first, plus corrections.
    public var maxAttempts: Int

    private let settings: AgentSettings
    private let backend: (any AgentBackend)?
    private let runs: AgentRunLog?

    /// - Parameter runs: where each suggestion is recorded as a run for the
    ///   Agent sessions panel, which can also stop it. Nil records nothing.
    public init(
        settings: AgentSettings,
        backend: (any AgentBackend)?,
        maxAttempts: Int = 2,
        runs: AgentRunLog? = nil
    ) {
        self.settings = settings
        self.backend = backend
        self.maxAttempts = max(1, maxAttempts)
        self.runs = runs
    }

    public func generate(_ input: ReviewSuggestionInput) async -> ReviewSuggestionResult {
        if let reason = GuideGenerator.agentOffReason(for: settings) {
            return .agentOff(reason)
        }
        guard let backend else {
            return .agentOff(.noBackend)
        }
        return await AgentRunLog.record(
            in: runs,
            job: .suggestion(input.diff.ref.key),
            note: input.steering,
            backend: backend,
            status: { $0.runStatus },
            work: { backend in await suggest(input, backend: backend) }
        )
    }

    private func suggest(
        _ input: ReviewSuggestionInput,
        backend: any AgentBackend
    ) async -> ReviewSuggestionResult {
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
            } catch let AgentError.invalidOutput(text) {
                if let recovered = ReviewSuggestionValidator.recover(text, files: input.diff.files) {
                    return .ready(recovered)
                }
                lastProblems = [.notAnObject]
                prompt = ReviewSuggestionPrompt.correction(lastProblems)
                continue
            } catch {
                return .failed(.agent(Self.agentError(error)))
            }
            do throws(ReviewSuggestionValidationError) {
                guard let structured = reply.structured ?? StructuredOutput.parse(reply.text) else {
                    if let recovered = ReviewSuggestionValidator
                        .recover(reply.text, files: input.diff.files)
                    {
                        return .ready(recovered)
                    }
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
    /// Where its suggestions are recorded for the Agent sessions panel.
    public let runs: AgentRunLog?
    let offReason: GuideEngine.OffReason
    let run: Run

    public init(
        isSample: Bool,
        runs: AgentRunLog? = nil,
        offReason: @escaping GuideEngine.OffReason,
        run: @escaping Run
    ) {
        self.isSample = isSample
        self.runs = runs
        self.offReason = offReason
        self.run = run
    }

    /// The sample workspace: `SampleReviewSuggestion` after a short pause,
    /// whatever the agent settings. Nothing leaves the Mac.
    public static func sample(delay: Duration = .milliseconds(300)) -> ReviewSuggestionEngine {
        ReviewSuggestionEngine(isSample: true, offReason: { _ in nil }, run: { input, _ in
            try? await Task.sleep(for: delay)
            guard let suggestion = SampleReviewSuggestion.suggestion(for: input.diff) else {
                return .ready(ReviewSuggestion(confidence: .low, rationale: "", body: ""))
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
            -> (any AgentBackend)? = { AgentBackends.make(for: $0) },
        runs: AgentRunLog? = nil
    ) -> ReviewSuggestionEngine {
        ReviewSuggestionEngine(
            isSample: false,
            runs: runs,
            offReason: GuideGenerator.agentOffReason(for:)
        ) { input, settings in
            if let reason = GuideGenerator.agentOffReason(for: settings) {
                return .agentOff(reason)
            }
            if let shared = await sharedBackend(settings) {
                return await ReviewSuggestionGenerator(settings: settings, backend: shared, runs: runs)
                    .generate(input)
            }
            let backend = makeBackend(settings)
            let result = await ReviewSuggestionGenerator(settings: settings, backend: backend, runs: runs)
                .generate(input)
            await backend?.shutdown()
            return result
        }
    }
}
