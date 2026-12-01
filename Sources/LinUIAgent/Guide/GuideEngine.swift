import Foundation

/// Where a review's Guide comes from.
public struct GuideEngine: Sendable {
    /// Why the agent is off for `settings`, or nil when the engine may run.
    public typealias OffReason = @Sendable (AgentSettings) -> GuideAgentOffReason?
    public typealias Run = @Sendable (
        GuideInput,
        AgentSettings,
        @escaping @Sendable (GuideProgress) -> Void
    ) async -> GuideResult

    /// True for the sample workspace's built-in Guide.
    public let isSample: Bool
    /// Where its generations are recorded for the Agent sessions panel; the
    /// Guide's model handles Retry and steering notes there.
    public let runs: AgentRunLog?
    let offReason: OffReason
    let run: Run

    public init(
        isSample: Bool,
        runs: AgentRunLog? = nil,
        offReason: @escaping OffReason,
        run: @escaping Run
    ) {
        self.isSample = isSample
        self.runs = runs
        self.offReason = offReason
        self.run = run
    }

    /// The sample workspace: `SampleGuide` after a short pause, whatever the
    /// agent settings. Nothing leaves the Mac.
    public static func sample(delay: Duration = .milliseconds(300)) -> GuideEngine {
        GuideEngine(isSample: true, offReason: { _ in nil }, run: { input, _, progress in
            progress(.validating)
            try? await Task.sleep(for: delay)
            guard let guide = SampleGuide.guide(for: input.diff) else {
                return .failed(.noFiles)
            }
            return .ready(guide)
        })
    }

    /// The agent Settings › Agent selects, through `GuideGenerator`. While
    /// the agent is off (`GuideGenerator.agentOffReason`) no backend is made
    /// and nothing is sent.
    /// - Parameters:
    ///   - sharedBackend: the backend the app already runs for these
    ///     settings (triage's, in `AppInbox`), used as is and left running.
    ///   - makeBackend: without a shared one, a backend made for this
    ///     generation alone and shut down afterwards.
    ///   - runs: where generations are recorded for the Agent sessions panel.
    public static func agent(
        sharedBackend: @escaping @MainActor @Sendable (AgentSettings) -> (any AgentBackend)? = { _ in nil },
        makeBackend: @escaping @Sendable (AgentSettings)
            -> (any AgentBackend)? = { AgentBackends.make(for: $0) },
        runs: AgentRunLog? = nil
    ) -> GuideEngine {
        GuideEngine(
            isSample: false,
            runs: runs,
            offReason: GuideGenerator.agentOffReason(for:)
        ) { input, settings, progress in
            if let reason = GuideGenerator.agentOffReason(for: settings) {
                return .agentOff(reason)
            }
            if let shared = await sharedBackend(settings) {
                return await GuideGenerator(settings: settings, backend: shared, runs: runs).generate(
                    input,
                    progress: progress
                )
            }
            let backend = makeBackend(settings)
            let result = await GuideGenerator(settings: settings, backend: backend, runs: runs).generate(
                input,
                progress: progress
            )
            await backend?.shutdown()
            return result
        }
    }
}

/// A Guide and what it was made for.
public struct GeneratedGuide: Equatable, Sendable {
    public var guide: Guide
    /// The pull request head the Guide was made for.
    public var headSHA: String?
    public var isSample: Bool
    /// True when it was read from the `GuideStore` rather than made now.
    public var isCached: Bool
    /// When it was made, or, for a cached one, when it was stored.
    public var createdAt: Date

    public init(guide: Guide, headSHA: String?, isSample: Bool, isCached: Bool = false, createdAt: Date) {
        self.guide = guide
        self.headSHA = headSHA
        self.isSample = isSample
        self.isCached = isCached
        self.createdAt = createdAt
    }
}
