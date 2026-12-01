import Foundation
import GitHubAPI
import Observation

/// The Guide tab's state for one pull request review.
///
/// The pane calls `update(diff:settings:autoStart:)` whenever the diff loads
/// or the agent settings change. For each head commit it first reads the
/// `GuideStore`: a Guide stored for that head is shown without asking the
/// agent, whether the agent is on or off.
///
/// Without one, the newest Guide stored for an older head is shown as out
/// of date (`isStale`), labelled with the commit it was made for, and the
/// tab offers Regenerate rather than replacing what the reviewer is reading.
/// With no Guide at all and the agent on, one is made while the Guide tab or
/// the Grouped diff is on screen. With the agent off, or its privacy note
/// not acknowledged, the engine never runs.
///
/// Regenerate makes a Guide for the loaded head. Only a valid Guide replaces
/// the shown one and the stored one; a failure is reported and the previous
/// Guide stays.
@MainActor
@Observable
public final class ReviewGuideModel {
    public enum Phase: Equatable, Sendable {
        /// The pull request hasn't loaded.
        case waitingForDiff
        /// Reading the store for the loaded head.
        case lookingUp
        case agentOff(GuideAgentOffReason)
        /// The agent is on, but nothing asked for a Guide yet.
        case idle
        case generating(GuideProgress?)
        case ready
        case failed(GuideFailure)
    }

    public private(set) var phase: Phase = .waitingForDiff
    /// The Guide shown: for the loaded head, or, when `isStale`, for an
    /// older one. It stays while a regeneration runs or fails.
    public private(set) var generated: GeneratedGuide?
    /// `generated` laid over the loaded diff.
    public private(set) var outline: GuideOutline?

    public let engine: GuideEngine
    /// The issue the pull request is linked to, sent with the prompt.
    public var linkedIssue: GuideLinkedIssue?

    @ObservationIgnored private let store: (any GuideStore)?
    @ObservationIgnored private let loadCommits: @Sendable (PullRequestRef) async -> [PullRequestCommit]
    @ObservationIgnored private let now: @Sendable () -> Date
    /// The loaded diff. Observed, so `isStale` follows a new push.
    private var diff: PullRequestDiff?
    @ObservationIgnored private var settings = AgentSettings()
    @ObservationIgnored private var autoStart = false
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Bumped for each generation, so a cancelled one can't install its result.
    @ObservationIgnored private var generation = 0
    /// The head a generation failed for; it isn't retried until asked.
    @ObservationIgnored private var failedHead: String??
    /// The head the store was last read for, and whether that read runs.
    @ObservationIgnored private var lookedUpHead: String??
    @ObservationIgnored private var isLookingUp = false
    @ObservationIgnored private var lookupToken = 0

    /// - Parameter store: where Guides are kept per pull request and head.
    ///   Nil keeps nothing (the sample workspace).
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
        isGenerating || isLookingUp
    }

    /// Whether Regenerate would run: there is a diff and the agent is on.
    public var canRegenerate: Bool {
        diff != nil && engine.offReason(settings) == nil && !isBusy
    }

    /// True when the Guide shown was made for another head commit than the
    /// loaded one: the pull request has new commits since.
    public var isStale: Bool {
        guard let generated, let diff else {
            return false
        }
        return !Self.sameHead(generated.headSHA, diff.metadata.headSHA)
    }

    /// The loaded head commit.
    public var headSHA: String? {
        diff?.metadata.headSHA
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
        if diff != newDiff {
            diff = newDiff
            relayout()
            engine.runs?.register(self, for: AgentJob.guide(newDiff.ref.key).target)
        }
        if lookedUpHead != .some(newDiff.metadata.headSHA) {
            lookUp(newDiff)
        }
        resolve()
    }

    /// Makes the Guide again for the loaded head. The Guide shown, and the
    /// one stored, are replaced only by a valid new one. Does nothing while
    /// the agent is off.
    /// - Parameter steering: the reviewer's note from the Agent sessions
    ///   panel, sent with the prompt.
    public func regenerate(steering: String? = nil) {
        guard let diff, engine.offReason(settings) == nil else {
            return
        }
        cancel()
        start(diff, steering: steering)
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

    /// Waits for the store read and any generation. For tests.
    public func waitUntilSettled() async {
        for _ in 0 ..< 1000 where isBusy {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: Deciding

    /// Settles the phase for the loaded diff and settings, starting a
    /// generation only when there is no Guide at all.
    private func resolve() {
        guard let diff else {
            return
        }
        if let offReason = engine.offReason(settings) {
            resolveAgentOff(offReason)
            return
        }
        if isGenerating {
            return
        }
        if generated != nil {
            // An out-of-date Guide is offered for regeneration, not replaced
            // while the reviewer may be reading it.
            switch phase {
            case .agentOff, .lookingUp, .idle, .waitingForDiff:
                phase = .ready
            case .generating, .ready, .failed:
                break
            }
            return
        }
        if isLookingUp {
            phase = .lookingUp
            return
        }
        if case .failed = phase, failedHead == .some(diff.metadata.headSHA) {
            return
        }
        if autoStart {
            start(diff)
        } else {
            phase = .idle
        }
    }

    /// Nothing is sent while the agent is off; a Guide already made or
    /// stored stays on screen.
    private func resolveAgentOff(_ reason: GuideAgentOffReason) {
        cancel()
        if generated != nil {
            if phase != .ready {
                phase = .ready
            }
        } else {
            phase = isLookingUp ? .lookingUp : .agentOff(reason)
        }
    }

    // MARK: Store

    /// Reads the store for `diff`'s head: the Guide for that head, else,
    /// when nothing is shown yet, the newest one for an older head.
    private func lookUp(_ diff: PullRequestDiff) {
        let head = diff.metadata.headSHA
        lookedUpHead = .some(head)
        lookupToken += 1
        let token = lookupToken
        guard let store, !engine.isSample, let head else {
            isLookingUp = false
            return
        }
        let key = GuideCacheKey(pullRequest: diff.ref.key, headSHA: head)
        let wantsLatest = generated == nil
        isLookingUp = true
        Task {
            var found = await store.entry(for: key)
            if found == nil, wantsLatest {
                found = await store.latest(for: key.pullRequest)
            }
            self.finishLookUp(found, token: token)
        }
    }

    private func finishLookUp(_ found: StoredGuide?, token: Int) {
        guard token == lookupToken else {
            return
        }
        isLookingUp = false
        if let found, let diff {
            let isCurrent = Self.sameHead(found.key.headSHA, diff.metadata.headSHA)
            // A stored Guide never hides a newer one already shown.
            if isCurrent ? !Self.sameHead(generated?.headSHA, diff.metadata.headSHA) : generated == nil {
                install(GeneratedGuide(
                    guide: found.guide,
                    headSHA: found.key.headSHA,
                    isSample: false,
                    isCached: true,
                    createdAt: found.savedAt
                ))
            }
        }
        resolve()
    }

    // MARK: Generating

    private func start(_ diff: PullRequestDiff, steering: String? = nil) {
        generation += 1
        let token = generation
        let settings = settings
        let engine = engine
        let issue = linkedIssue
        let loadCommits = loadCommits
        let store = engine.isSample ? nil : store
        failedHead = nil
        phase = .generating(nil)
        // Holds the model until the generation ends; `cancel()` ends it early.
        task = Task {
            let commits = await loadCommits(diff.ref)
            let input = GuideInput(diff: diff, commits: commits, issue: issue, steering: steering)
            let result = await engine.run(input, settings) { progress in
                Task { @MainActor in
                    self.report(progress, token: token)
                }
            }
            // Only a valid Guide is stored, under the head it was made for.
            if case let .ready(guide) = result, let store, let head = diff.metadata.headSHA {
                await store.save(guide, for: GuideCacheKey(pullRequest: diff.ref.key, headSHA: head))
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

    private func finish(_ result: GuideResult, for madeFor: PullRequestDiff, token: Int) {
        guard token == generation else {
            return
        }
        task = nil
        switch result {
        case let .ready(guide):
            let made = GeneratedGuide(
                guide: guide,
                headSHA: madeFor.metadata.headSHA,
                isSample: engine.isSample,
                createdAt: now()
            )
            let isCurrent = Self.sameHead(made.headSHA, diff?.metadata.headSHA)
            if !isCurrent, generated == nil {
                // A push landed before any Guide was on screen: nobody is
                // reading this one, so the new head's Guide is read from
                // the store or made instead (this one is stored already).
                phase = .idle
            } else {
                // A Guide on screen for an older head is replaced by this
                // newer one, still out of date if the head moved again. It
                // never replaces a Guide for the loaded head.
                if isCurrent || isStale {
                    install(made)
                }
                phase = .ready
            }
        case let .agentOff(reason):
            phase = generated == nil ? .agentOff(reason) : .ready
        case let .failed(failure):
            failedHead = .some(madeFor.metadata.headSHA)
            phase = .failed(failure)
        }
        resolve()
    }

    // MARK: Showing

    private func install(_ guide: GeneratedGuide) {
        generated = guide
        relayout()
        if !isGenerating {
            phase = .ready
        }
    }

    /// Lays the Guide over the loaded diff. A Guide for an older head keeps
    /// the files it knows; the rest show as not in the guide.
    private func relayout() {
        guard let generated, let diff else {
            outline = nil
            return
        }
        outline = GuideOutline(guide: generated.guide, diff: diff)
    }

    private static func sameHead(_ lhs: String?, _ rhs: String?) -> Bool {
        lhs?.lowercased() == rhs?.lowercased()
    }
}
