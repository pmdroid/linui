import Foundation
import GitHubAPI
@testable import LinUIAgent
import Testing

/// Counts the backends a Guide engine makes. Each gets the sample Guide as
/// its answer.
private final class BackendFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var made = 0

    var madeCount: Int {
        lock.withLock { made }
    }

    func make(_: AgentSettings) -> (any AgentBackend)? {
        lock.withLock { made += 1 }
        return FakeBackend { _ in
            let data = try SampleGuide.json.encoded()
            return String(bytes: data, encoding: .utf8) ?? ""
        }
    }
}

/// The Guide tab's state: the agent opt-in, generation, the sample Guide
/// (PAS-3076), and the `GuideStore` it shares with the inbox's Guide
/// summaries (PAS-3079).
@MainActor
struct ReviewGuideModelTests {
    private let diff = PullRequestDiff(SamplePullRequest
        .snapshot(now: Date(timeIntervalSince1970: 1_800_000_000)))

    private var key: GuideCacheKey {
        get throws {
            try GuideCacheKey(pullRequest: diff.ref.key, headSHA: #require(diff.metadata.headSHA))
        }
    }

    private func waitUntilSettled(_ model: ReviewGuideModel) async {
        for _ in 0 ..< 500 where model.isBusy {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test(arguments: [
        (AgentSettings(), GuideAgentOffReason.disabled),
        (AgentSettings(isEnabled: true, acknowledgedPrivacyNote: 1), .privacyNoteNotAcknowledged),
        (AgentSettings(isEnabled: false, acknowledgedPrivacyNote: AgentPrivacyNote.version), .disabled),
    ])
    func withTheAgentOffTheGuideExplainsWhyAndNeverCallsIt(
        settings: AgentSettings,
        reason: GuideAgentOffReason
    ) async {
        let factory = BackendFactory()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make))

        model.update(diff: diff, settings: settings, autoStart: true)
        model.regenerate()
        await waitUntilSettled(model)

        #expect(model.phase == .agentOff(reason))
        #expect(model.outline == nil)
        #expect(!model.canRegenerate)
        #expect(factory.madeCount == 0)
    }

    @Test func withTheAgentOnTheGuideIsMadeOnceAndStored() async throws {
        let factory = BackendFactory()
        let store = InMemoryGuideStore()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), store: store)

        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        #expect(model.phase == .lookingUp)
        await waitUntilSettled(model)

        #expect(model.phase == .ready)
        let outline = try #require(model.outline)
        #expect(outline.sections.first?.kind == .core)
        #expect(model.generated?.headSHA == diff.metadata.headSHA)
        #expect(model.generated?.isSample == false)
        #expect(model.generated?.isCached == false)
        #expect(factory.madeCount == 1)
        // Stored under the pull request, head and schema version, where the
        // inbox's Guide summary reads it.
        #expect(try await store.guide(for: key) == model.generated?.guide)

        // Reopening the review finds it without asking the agent again.
        let reopened = ReviewGuideModel(engine: .agent(makeBackend: factory.make), store: store)
        reopened.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(reopened)
        #expect(reopened.phase == .ready)
        #expect(reopened.outline == outline)
        #expect(reopened.generated?.isCached == true)
        #expect(factory.madeCount == 1)
    }

    @Test func aRelaunchReadsTheGuideFromDisk() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("review-guides-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = BackendFactory()
        let first = ReviewGuideModel(
            engine: .agent(makeBackend: factory.make),
            store: FileGuideStore(directory: directory)
        )
        first.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(first)
        #expect(first.phase == .ready)

        let relaunched = ReviewGuideModel(
            engine: .agent(makeBackend: factory.make),
            store: FileGuideStore(directory: directory)
        )
        relaunched.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(relaunched)

        #expect(relaunched.phase == .ready)
        #expect(relaunched.outline == first.outline)
        #expect(factory.madeCount == 1)
    }

    /// A Guide the inbox's summaries made for this head (PAS-3078) shows in
    /// the Review tab. Showing it sends nothing, so it shows with the agent
    /// off too, and Regenerate stays off.
    @Test func aGuideTheInboxStoredShowsWithoutTheAgent() async throws {
        let guide = try #require(SampleGuide.guide(for: diff))
        let factory = BackendFactory()
        let model = try ReviewGuideModel(
            engine: .agent(makeBackend: factory.make),
            store: InMemoryGuideStore([key: guide])
        )

        model.update(diff: diff, settings: AgentSettings(), autoStart: true)
        await waitUntilSettled(model)

        #expect(model.phase == .ready)
        #expect(model.generated?.guide == guide)
        #expect(model.generated?.isCached == true)
        #expect(!model.canRegenerate)
        #expect(factory.madeCount == 0)
    }

    /// A Guide stored only for an older head is never shown as current: it
    /// shows marked out of date, with the commit it was made for (PAS-3077).
    @Test func aGuideStoredForAnotherHeadIsShownOutOfDate() async throws {
        let guide = try #require(SampleGuide.guide(for: diff))
        let store = try InMemoryGuideStore([key: guide])
        let model = ReviewGuideModel(engine: .agent(makeBackend: BackendFactory().make), store: store)
        var pushed = diff
        pushed.metadata.headSHA = "0ddba11"

        model.update(diff: pushed, settings: AgentSettings(), autoStart: true)
        await waitUntilSettled(model)

        #expect(model.isStale)
        #expect(model.generated?.headSHA == diff.metadata.headSHA)
        #expect(model.phase == .ready)
        #expect(!model.canRegenerate)
    }

    /// With a backend the app already runs (triage's), the Guide uses it
    /// and leaves it running, instead of starting an agent of its own.
    @Test func aSharedBackendIsUsedAndLeftRunning() async {
        let factory = BackendFactory()
        let shared = FakeBackend { _ in
            let data = try SampleGuide.json.encoded()
            return String(bytes: data, encoding: .utf8) ?? ""
        }
        let model = ReviewGuideModel(engine: .agent(
            sharedBackend: { _ in shared },
            makeBackend: factory.make
        ))

        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(model)

        #expect(model.phase == .ready)
        #expect(factory.madeCount == 0)
        #expect(await shared.sessionCount == 1)
        #expect(await shared.isShutDown == false)
    }

    @Test func nothingIsMadeUntilTheGuideIsOnScreen() {
        let factory = BackendFactory()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make))

        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: false)

        #expect(model.phase == .idle)
        #expect(factory.madeCount == 0)
    }

    @Test func turningTheAgentOffKeepsAGuideAlreadyMade() async {
        let factory = BackendFactory()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make))
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(model)

        model.update(diff: diff, settings: AgentSettings(), autoStart: true)

        #expect(model.phase == .ready)
        #expect(model.outline != nil)
        #expect(!model.canRegenerate)
    }

    @Test func regenerateAsksTheAgentAgainAndReplacesTheStoredGuide() async throws {
        let factory = BackendFactory()
        let store = InMemoryGuideStore()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), store: store)
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(model)

        model.regenerate()
        #expect(model.isGenerating)
        #expect(model.outline != nil)
        await waitUntilSettled(model)

        #expect(model.phase == .ready)
        #expect(model.generated?.isCached == false)
        #expect(factory.madeCount == 2)
        #expect(try await store.guide(for: key) == model.generated?.guide)
        #expect(await store.count == 1)
    }

    @Test func aFailedGenerationIsNotRetriedOnItsOwn() async {
        let engine = GuideEngine(isSample: false, offReason: { _ in nil }, run: { _, _, _ in
            .failed(.agent(.timedOut(seconds: 60)))
        })
        let model = ReviewGuideModel(engine: engine)
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(model)
        #expect(model.phase == .failed(.agent(.timedOut(seconds: 60))))

        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)

        #expect(model.phase == .failed(.agent(.timedOut(seconds: 60))))
        #expect(model.canRegenerate)
    }

    /// A push keeps the Guide on screen, marked out of date, rather than
    /// dropping or silently replacing it (PAS-3077).
    @Test func aNewPushKeepsTheOldGuideMarkedOutOfDate() async {
        let factory = BackendFactory()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make))
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(model)
        var pushed = diff
        pushed.metadata.headSHA = "0ddba11"

        model.update(diff: pushed, settings: AgentSettings(), autoStart: true)

        #expect(model.isStale)
        #expect(model.generated?.headSHA == diff.metadata.headSHA)
        #expect(model.outline != nil)
        #expect(model.phase == .ready)
        #expect(!model.canRegenerate)
    }

    /// A push while the Guide is made: the old head's Guide is stored under
    /// that head, and the new head gets its own instead of a stuck spinner.
    @Test func aPushDuringAGenerationMakesTheNewHeadsGuide() async throws {
        let engine = GuideEngine(
            isSample: false,
            offReason: GuideGenerator.agentOffReason(for:)
        ) { input, _, _ in
            try? await Task.sleep(for: .milliseconds(50))
            return SampleGuide.guide(for: input.diff).map(GuideResult.ready) ?? .failed(.noFiles)
        }
        let store = InMemoryGuideStore()
        let model = ReviewGuideModel(engine: engine, store: store)
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        for _ in 0 ..< 500 where !model.isGenerating {
            try? await Task.sleep(for: .milliseconds(5))
        }
        var pushed = diff
        pushed.metadata.headSHA = "0ddba11"

        model.update(diff: pushed, settings: GuideFixtures.activeSettings, autoStart: true)
        for _ in 0 ..< 500 where model.generated?.headSHA != "0ddba11" {
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(model.phase == .ready)
        #expect(model.generated?.headSHA == "0ddba11")
        #expect(try await store.guide(for: key) != nil)
        #expect(await store.count == 2)
    }

    @Test func theSampleWorkspaceShowsTheSampleGuideWithoutAnAgent() async throws {
        let store = InMemoryGuideStore()
        let model = ReviewGuideModel(engine: .sample(delay: .zero), store: store)

        model.update(diff: diff, settings: AgentSettings(), autoStart: true)
        await waitUntilSettled(model)

        #expect(model.phase == .ready)
        #expect(model.generated?.isSample == true)
        let outline = try #require(model.outline)
        #expect(outline.sections.map(\.id) == [
            "vector-clocks",
            "call-sites",
            "legacy-clocks",
            "clock-tests",
            "fixtures",
        ])
        #expect(model.canRegenerate)
        // The fixture is never stored for a real pull request's summary.
        #expect(try await store.guide(for: key) == nil)
    }
}
