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
    /// and nothing is sent.
    /// - Parameters:
    ///   - sharedBackend: the backend the app already runs for these
    ///     settings (triage's, in `AppInbox`), used as is and left running.
    ///   - makeBackend: without a shared one, a backend made for this
    ///     generation alone and shut down afterwards.
    public static func agent(
        sharedBackend: @escaping @MainActor @Sendable (AgentSettings) -> (any AgentBackend)? = { _ in nil },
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
            if let shared = await sharedBackend(settings) {
                return await GuideGenerator(settings: settings, backend: shared).generate(
                    input,
                    progress: progress
                )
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
    /// True when it was read from the `GuideStore` rather than made now.
    public var isCached: Bool
    /// When it was made, or when it was read from the store.
    public var createdAt: Date

    public init(guide: Guide, headSHA: String?, isSample: Bool, isCached: Bool = false, createdAt: Date) {
        self.guide = guide
        self.headSHA = headSHA
        self.isSample = isSample
        self.isCached = isCached
        self.createdAt = createdAt
    }
}

/// The Guide tab's state for one pull request review.
///
/// The pane calls `update(diff:settings:autoStart:)` whenever the diff loads
/// or the agent settings change. With a `GuideStore` (the app's, shared with
/// the inbox's Guide summaries), it first reads the Guide stored for the
/// head commit, and shows it whatever the agent settings, since showing it
/// sends nothing. Without one, and with the agent off or its privacy note
/// not acknowledged, the phase is `.agentOff` and the engine never runs.
/// With the agent on, the Guide is made once per head commit, while the
/// Guide tab or the Grouped diff is on screen, and stored under that head.
@MainActor
@Observable
public final class ReviewGuideModel {
    public enum Phase: Equatable, Sendable {
        /// The pull request hasn't loaded.
        case waitingForDiff
        /// Reading the Guide stored for the head commit.
        case lookingUp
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

    /// Where Guides are kept by pull request, head commit and schema
    /// version. Nil keeps them in this model only (the sample workspace).
    @ObservationIgnored private let store: (any GuideStore)?
    @ObservationIgnored private let loadCommits: @Sendable (PullRequestRef) async -> [PullRequestCommit]
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var diff: PullRequestDiff?
    @ObservationIgnored private var settings = AgentSettings()
    @ObservationIgnored private var autoStart = false
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Bumped for each generation, so a cancelled one can't install its result.
    @ObservationIgnored private var generation = 0
    /// The head a generation failed for; it isn't retried until asked.
    @ObservationIgnored private var failedHead: String??
    @ObservationIgnored private var lookup: Task<Void, Never>?
    /// The key being read from the store.
    @ObservationIgnored private var lookingUp: GuideCacheKey?
    /// The last key read from the store, so each head is read once.
    @ObservationIgnored private var checked: GuideCacheKey?

    public init(
        engine: GuideEngine,
        linkedIssue: GuideLinkedIssue? = nil,
        store: (any GuideStore)? = nil,
        loadCommits: @escaping @Sendable (PullRequestRef) async -> [PullRequestCommit] = { _ in [] },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.engine = engine
        self.linkedIssue = linkedIssue
        // The sample Guide is neither read from nor saved to a store.
        self.store = engine.isSample ? nil : store
        self.loadCommits = loadCommits
        self.now = now
    }

    public var isGenerating: Bool {
        if case .generating = phase {
            return true
        }
        return false
    }

    /// True while a generation runs or the store is being read.
    public var isBusy: Bool {
        isGenerating || phase == .lookingUp
    }

    /// Whether Regenerate would run: there is a diff and the agent is on.
    public var canRegenerate: Bool {
        diff != nil && engine.offReason(settings) == nil && !isBusy
    }

    /// Follows the loaded diff and the agent settings.
    /// - Parameter autoStart: true while the Guide or the Grouped diff is
    ///   on screen. Only then does a missing Guide get made.
    public func update(diff newDiff: PullRequestDiff?, settings newSettings: AgentSettings, autoStart: Bool) {
        settings = newSettings
        self.autoStart = autoStart
        guard let newDiff else {
            phase = .waitingForDiff
            return
        }
        follow(newDiff)
        if lookUpIfNeeded(newDiff) {
            // `found` comes back here once the store answers.
            return
        }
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

    /// Keeps the Guide when the reloaded diff has the same head commit.
    private func follow(_ newDiff: PullRequestDiff) {
        if diff != newDiff {
            diff = newDiff
            install(generated, for: newDiff)
        }
    }

    /// Reads the stored Guide for `newDiff`'s head unless there is one on
    /// screen, a generation runs, or this head was read already. Returns
    /// true while the store is being read.
    private func lookUpIfNeeded(_ newDiff: PullRequestDiff) -> Bool {
        guard let store, generated == nil, !isGenerating, let key = Self.cacheKey(newDiff),
              key != checked
        else {
            return false
        }
        phase = .lookingUp
        guard key != lookingUp else {
            return true
        }
        lookup?.cancel()
        lookingUp = key
        lookup = Task {
            let stored = await store.guide(for: key)
            self.found(stored, for: key)
        }
        return true
    }

    private func found(_ stored: Guide?, for key: GuideCacheKey) {
        guard key == lookingUp else {
            return
        }
        lookup = nil
        lookingUp = nil
        checked = key
        guard let diff else {
            return
        }
        if let stored, Self.cacheKey(diff) == key, generated == nil {
            install(
                GeneratedGuide(
                    guide: stored,
                    headSHA: key.headSHA,
                    isSample: false,
                    isCached: true,
                    createdAt: now()
                ),
                for: diff
            )
        }
        update(diff: diff, settings: settings, autoStart: autoStart)
    }

    /// Stops reading the store; the next `update` reads it again.
    private func stopLookup() {
        lookup?.cancel()
        lookup = nil
        lookingUp = nil
        if phase == .lookingUp {
            phase = generated == nil ? .idle : .ready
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

    /// Makes the Guide again, replacing the one shown (and stored) when it
    /// succeeds. Does nothing while the agent is off.
    public func regenerate() {
        guard let diff, engine.offReason(settings) == nil else {
            return
        }
        if lookingUp != nil {
            stopLookup()
            checked = Self.cacheKey(diff)
        }
        cancel()
        start(diff)
    }

    /// Stops a running generation or store read, for example when the pane
    /// closes.
    public func cancel() {
        stopLookup()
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

    /// Where `diff`'s Guide is stored. Without a head commit the Guide can't
    /// be matched to a push, so it isn't stored.
    private static func cacheKey(_ diff: PullRequestDiff) -> GuideCacheKey? {
        diff.metadata.headSHA.map { GuideCacheKey(pullRequest: diff.ref.key, headSHA: $0) }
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
        let store = store
        let key = Self.cacheKey(diff)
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
            // Stored under the head it was made from, even if the pane
            // moved on, so the inbox and a reopened review find it.
            if case let .ready(guide) = result, let store, let key {
                await store.save(guide, for: key)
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
        guard token == generation else {
            return
        }
        task = nil
        guard let current = self.diff, current.metadata.headSHA == diff.metadata.headSHA else {
            // A push landed while it ran: look up or make the new head's Guide.
            phase = .idle
            if let current = self.diff {
                update(diff: current, settings: settings, autoStart: autoStart)
            }
            return
        }
        switch result {
        case let .ready(guide):
            let made = GeneratedGuide(
                guide: guide,
                headSHA: diff.metadata.headSHA,
                isSample: engine.isSample,
                createdAt: now()
            )
            checked = Self.cacheKey(diff)
            phase = .ready
            install(made, for: current)
        case let .agentOff(reason):
            phase = generated == nil ? .agentOff(reason) : .ready
        case let .failed(failure):
            failedHead = .some(diff.metadata.headSHA)
            phase = .failed(failure)
        }
    }
}
