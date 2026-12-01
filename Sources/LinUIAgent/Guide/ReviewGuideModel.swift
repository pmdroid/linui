import Foundation
import GitHubAPI
import Observation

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
    let offReason: OffReason
    let run: Run

    public init(isSample: Bool, offReason: @escaping OffReason, run: @escaping Run) {
        self.isSample = isSample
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
    /// and nothing is sent. Each generation starts its own backend and shuts
    /// it down afterwards.
    public static func agent(
        makeBackend: @escaping @Sendable (AgentSettings)
            -> (any AgentBackend)? = { AgentBackends.make(for: $0) }
    ) -> GuideEngine {
        GuideEngine(
            isSample: false,
            offReason: GuideGenerator.agentOffReason(for:)
        ) { input, settings, progress in
            if let reason = GuideGenerator.agentOffReason(for: settings) {
                return .agentOff(reason)
            }
            let backend = makeBackend(settings)
            let result = await GuideGenerator(settings: settings, backend: backend).generate(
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
    public var createdAt: Date

    public init(guide: Guide, headSHA: String?, isSample: Bool, createdAt: Date) {
        self.guide = guide
        self.headSHA = headSHA
        self.isSample = isSample
        self.createdAt = createdAt
    }
}

/// Guides made in this run of the app, by pull request and head commit, so
/// reopening an issue's Review tab doesn't ask the agent again. A push makes
/// a new head, which misses. Not saved to disk.
@MainActor
public final class GuideMemory {
    public static let shared = GuideMemory()

    private var guides: [String: GeneratedGuide] = [:]

    public init() {}

    public func guide(for diff: PullRequestDiff) -> GeneratedGuide? {
        Self.key(diff).flatMap { guides[$0] }
    }

    public func remember(_ guide: GeneratedGuide, for diff: PullRequestDiff) {
        if let key = Self.key(diff) {
            guides[key] = guide
        }
    }

    public func forget(_ diff: PullRequestDiff) {
        if let key = Self.key(diff) {
            guides[key] = nil
        }
    }

    /// Without a head commit the Guide can't be matched to a push, so it
    /// isn't kept.
    private static func key(_ diff: PullRequestDiff) -> String? {
        diff.metadata.headSHA.map { "\(diff.ref.key)@\($0)" }
    }
}

/// The Guide tab's state for one pull request review.
///
/// The pane calls `update(diff:settings:autoStart:)` whenever the diff loads
/// or the agent settings change. With the agent off, or its privacy note not
/// acknowledged, the phase is `.agentOff` and the engine never runs. With it
/// on, the Guide is made once per head commit, while the Guide tab or the
/// Grouped diff is on screen.
@MainActor
@Observable
public final class ReviewGuideModel {
    public enum Phase: Equatable, Sendable {
        /// The pull request hasn't loaded.
        case waitingForDiff
        case agentOff(GuideAgentOffReason)
        /// The agent is on, but nothing asked for a Guide yet.
        case idle
        case generating(GuideProgress?)
        case ready
        case failed(GuideFailure)
    }

    public private(set) var phase: Phase = .waitingForDiff
    /// The Guide for the loaded head commit. It stays while a regeneration
    /// runs or fails.
    public private(set) var generated: GeneratedGuide?
    /// `generated` laid over the loaded diff.
    public private(set) var outline: GuideOutline?

    public let engine: GuideEngine
    /// The issue the pull request is linked to, sent with the prompt.
    public var linkedIssue: GuideLinkedIssue?

    @ObservationIgnored private let memory: GuideMemory?
    @ObservationIgnored private let loadCommits: @Sendable (PullRequestRef) async -> [PullRequestCommit]
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var diff: PullRequestDiff?
    @ObservationIgnored private var settings = AgentSettings()
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Bumped for each generation, so a cancelled one can't install its result.
    @ObservationIgnored private var generation = 0
    /// The head a generation failed for; it isn't retried until asked.
    @ObservationIgnored private var failedHead: String??

    public init(
        engine: GuideEngine,
        linkedIssue: GuideLinkedIssue? = nil,
        memory: GuideMemory? = nil,
        loadCommits: @escaping @Sendable (PullRequestRef) async -> [PullRequestCommit] = { _ in [] },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.engine = engine
        self.linkedIssue = linkedIssue
        self.memory = memory
        self.loadCommits = loadCommits
        self.now = now
    }

    public var isGenerating: Bool {
        if case .generating = phase {
            return true
        }
        return false
    }

    /// Whether Regenerate would run: there is a diff and the agent is on.
    public var canRegenerate: Bool {
        diff != nil && engine.offReason(settings) == nil && !isGenerating
    }

    /// Follows the loaded diff and the agent settings.
    /// - Parameter autoStart: true while the Guide or the Grouped diff is
    ///   on screen. Only then does a missing Guide get made.
    public func update(diff newDiff: PullRequestDiff?, settings newSettings: AgentSettings, autoStart: Bool) {
        settings = newSettings
        guard let newDiff else {
            phase = .waitingForDiff
            return
        }
        follow(newDiff)
        if let offReason = engine.offReason(newSettings) {
            // Nothing is sent while the agent is off; a Guide already made stays.
            cancel()
            if generated == nil {
                phase = .agentOff(offReason)
            } else if !isReady {
                phase = .ready
            }
            return
        }
        if generated != nil {
            if case .agentOff = phase {
                phase = .ready
            }
            return
        }
        startIfNeeded(newDiff, autoStart: autoStart)
    }

    /// Keeps the Guide when the reloaded diff has the same head commit, and
    /// otherwise looks for one made earlier in this run.
    private func follow(_ newDiff: PullRequestDiff) {
        if diff != newDiff {
            diff = newDiff
            install(generated, for: newDiff)
        }
        if generated == nil, let remembered = memory?.guide(for: newDiff) {
            install(remembered, for: newDiff)
        }
    }

    /// Starts a generation unless one runs, the last one failed for this
    /// head, or the Guide isn't on screen.
    private func startIfNeeded(_ newDiff: PullRequestDiff, autoStart: Bool) {
        if isGenerating {
            return
        }
        if case .failed = phase, failedHead == .some(newDiff.metadata.headSHA) {
            return
        }
        if autoStart {
            start(newDiff)
        } else {
            phase = .idle
        }
    }

    /// Makes the Guide again, replacing the one shown when it succeeds. Does
    /// nothing while the agent is off.
    public func regenerate() {
        guard let diff, engine.offReason(settings) == nil else {
            return
        }
        memory?.forget(diff)
        cancel()
        start(diff)
    }

    /// Stops a running generation, for example when the pane closes.
    public func cancel() {
        task?.cancel()
        task = nil
        generation += 1
        if isGenerating {
            phase = generated == nil ? .idle : .ready
        }
    }

    private var isReady: Bool {
        phase == .ready
    }

    /// Shows `guide` when it was made for `diff`'s head commit, and drops it
    /// otherwise.
    private func install(_ guide: GeneratedGuide?, for diff: PullRequestDiff) {
        guard let guide, guide.headSHA == diff.metadata.headSHA else {
            generated = nil
            outline = nil
            if phase == .ready {
                phase = .idle
            }
            return
        }
        generated = guide
        outline = GuideOutline(guide: guide.guide, diff: diff)
        if !isGenerating {
            phase = .ready
        }
    }

    private func start(_ diff: PullRequestDiff) {
        generation += 1
        let token = generation
        let settings = settings
        let engine = engine
        let issue = linkedIssue
        let loadCommits = loadCommits
        failedHead = nil
        phase = .generating(nil)
        // Holds the model until the generation ends; `cancel()` ends it early.
        task = Task {
            let commits = await loadCommits(diff.ref)
            let input = GuideInput(diff: diff, commits: commits, issue: issue)
            let result = await engine.run(input, settings) { progress in
                Task { @MainActor in
                    self.report(progress, token: token)
                }
            }
            self.finish(result, for: diff, token: token)
        }
    }

    private func report(_ progress: GuideProgress, token: Int) {
        guard token == generation, isGenerating else {
            return
        }
        phase = .generating(progress)
    }

    private func finish(_ result: GuideResult, for diff: PullRequestDiff, token: Int) {
        guard token == generation, self.diff?.metadata.headSHA == diff.metadata.headSHA else {
            return
        }
        task = nil
        switch result {
        case let .ready(guide):
            let made = GeneratedGuide(
                guide: guide,
                headSHA: diff.metadata.headSHA,
                isSample: engine.isSample,
                createdAt: now()
            )
            phase = .ready
            install(made, for: self.diff ?? diff)
            if !engine.isSample {
                memory?.remember(made, for: diff)
            }
        case let .agentOff(reason):
            phase = generated == nil ? .agentOff(reason) : .ready
        case let .failed(failure):
            failedHead = .some(diff.metadata.headSHA)
            phase = .failed(failure)
        }
    }
}
