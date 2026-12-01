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

/// The Guide tab's state: the agent opt-in, generation, the sample Guide,
/// and the per-run memory (PAS-3076).
@MainActor
struct ReviewGuideModelTests {
    private let diff = PullRequestDiff(SamplePullRequest
        .snapshot(now: Date(timeIntervalSince1970: 1_800_000_000)))

    private func waitUntilSettled(_ model: ReviewGuideModel) async {
        for _ in 0 ..< 500 where model.isGenerating {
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

    @Test func withTheAgentOnTheGuideIsMadeOnceAndRemembered() async throws {
        let factory = BackendFactory()
        let memory = GuideMemory()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), memory: memory)

        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        #expect(model.isGenerating)
        await waitUntilSettled(model)

        #expect(model.phase == .ready)
        let outline = try #require(model.outline)
        #expect(outline.sections.first?.kind == .core)
        #expect(model.generated?.headSHA == diff.metadata.headSHA)
        #expect(model.generated?.isSample == false)
        #expect(factory.madeCount == 1)

        // Reopening the review finds it without asking the agent again.
        let reopened = ReviewGuideModel(engine: .agent(makeBackend: factory.make), memory: memory)
        reopened.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        #expect(reopened.phase == .ready)
        #expect(reopened.outline == outline)
        #expect(factory.madeCount == 1)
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

    @Test func regenerateAsksTheAgentAgain() async {
        let factory = BackendFactory()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), memory: GuideMemory())
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(model)

        model.regenerate()
        #expect(model.isGenerating)
        #expect(model.outline != nil)
        await waitUntilSettled(model)

        #expect(model.phase == .ready)
        #expect(factory.madeCount == 2)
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

    @Test func aNewPushDropsTheOldGuide() async {
        let factory = BackendFactory()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make))
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await waitUntilSettled(model)
        var pushed = diff
        pushed.metadata.headSHA = "0ddba11"

        model.update(diff: pushed, settings: AgentSettings(), autoStart: true)

        #expect(model.outline == nil)
        #expect(model.phase == .agentOff(.disabled))
    }

    @Test func theSampleWorkspaceShowsTheSampleGuideWithoutAnAgent() async throws {
        let model = ReviewGuideModel(engine: .sample(delay: .zero))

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
    }
}
