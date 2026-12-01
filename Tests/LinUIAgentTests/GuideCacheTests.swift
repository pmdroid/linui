import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// Makes backends that answer each prompt from `answers`, one backend
/// (generation) after another; the last answer repeats.
private final class ScriptedFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String]
    private var made = 0

    init(_ answers: [String]) {
        self.answers = answers
    }

    var madeCount: Int {
        lock.withLock { made }
    }

    func make(_: AgentSettings) -> (any AgentBackend)? {
        let answer = lock.withLock {
            made += 1
            return answers.count > 1 ? answers.removeFirst() : answers.first ?? ""
        }
        return FakeBackend { _ in answer }
    }
}

/// Guides stored by pull request and head commit, out-of-date Guides after a
/// push, and Regenerate (PAS-3077).
@MainActor
struct GuideCacheTests {
    private let diff = PullRequestDiff(SamplePullRequest
        .snapshot(now: Date(timeIntervalSince1970: 1_800_000_000)))
    private let valid: String
    private let invalid: String

    init() throws {
        valid = try GuideFixtures.text("guide-sample-pr.json")
        invalid = try GuideFixtures.text("guide-invalid.json")
    }

    private var key: GuideCacheKey {
        GuideCacheKey(pullRequest: diff.ref.key, headSHA: diff.metadata.headSHA ?? "")
    }

    private func pushed(_ head: String) -> PullRequestDiff {
        var pushed = diff
        pushed.metadata.headSHA = head
        return pushed
    }

    private func sampleGuide() throws -> Guide {
        try #require(SampleGuide.guide(for: diff))
    }

    // MARK: Hit and miss

    @Test(arguments: [true, false])
    func aGuideStoredForTheHeadIsShownWithoutTheAgent(agentOn: Bool) async throws {
        let factory = ScriptedFactory([valid])
        let store = try InMemoryGuideStore([key: sampleGuide()])
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), store: store)

        model.update(
            diff: diff,
            settings: agentOn ? GuideFixtures.activeSettings : AgentSettings(),
            autoStart: true
        )
        #expect(model.phase == .lookingUp)
        await model.waitUntilSettled()

        #expect(model.phase == .ready)
        #expect(try model.generated?.guide == sampleGuide())
        #expect(model.generated?.headSHA == diff.metadata.headSHA)
        #expect(!model.isStale)
        #expect(model.outline?.unguidedFiles.isEmpty == true)
        #expect(model.canRegenerate == agentOn)
        #expect(factory.madeCount == 0)
    }

    @Test func aMissMakesTheGuideOnceAndAReloadFindsItOnDisk() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("guide-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = ScriptedFactory([valid])
        let model = ReviewGuideModel(
            engine: .agent(makeBackend: factory.make),
            store: FileGuideStore(directory: directory)
        )

        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await model.waitUntilSettled()

        #expect(model.phase == .ready)
        #expect(factory.madeCount == 1)
        #expect(await FileGuideStore(directory: directory).entry(for: key)?.guide == model.generated?.guide)

        // The same commit in a new window, or after a relaunch.
        let reopened = ReviewGuideModel(
            engine: .agent(makeBackend: factory.make),
            store: FileGuideStore(directory: directory)
        )
        reopened.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await reopened.waitUntilSettled()

        #expect(reopened.phase == .ready)
        #expect(reopened.generated?.guide == model.generated?.guide)
        #expect(factory.madeCount == 1)
    }

    @Test func theSampleWorkspaceNeverReadsOrWritesTheStore() async {
        let store = InMemoryGuideStore()
        let model = ReviewGuideModel(engine: .sample(delay: .zero), store: store)

        model.update(diff: diff, settings: AgentSettings(), autoStart: true)
        await model.waitUntilSettled()

        #expect(model.phase == .ready)
        #expect(await store.saveCount == 0)
    }

    // MARK: Out of date

    @Test func aGuideForAnOlderHeadIsShownOutOfDateUntilRegenerated() async throws {
        let factory = ScriptedFactory([valid])
        let older = GuideCacheKey(pullRequest: diff.ref.key, headSHA: "0ld0ld0")
        let store = try InMemoryGuideStore([older: sampleGuide()])
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), store: store)

        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await model.waitUntilSettled()

        // Shown, labelled with its commit, and not replaced on its own.
        #expect(model.isStale)
        #expect(model.generated?.headSHA == "0ld0ld0")
        #expect(model.phase == .ready)
        #expect(model.outline != nil)
        #expect(model.canRegenerate)
        #expect(factory.madeCount == 0)

        model.regenerate()
        await model.waitUntilSettled()

        #expect(!model.isStale)
        #expect(model.generated?.headSHA == diff.metadata.headSHA)
        #expect(factory.madeCount == 1)
        #expect(await store.entry(for: key) != nil)
        #expect(await store.latest(for: diff.ref.key)?.key == key)
    }

    @Test func aPushWhileReadingKeepsTheGuideAndCachesTheNewOneUnderTheNewHead() async throws {
        let factory = ScriptedFactory([valid])
        let store = InMemoryGuideStore()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), store: store)
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await model.waitUntilSettled()
        let first = try #require(model.generated)

        let newHead = pushed("5eed5eed")
        model.update(diff: newHead, settings: GuideFixtures.activeSettings, autoStart: true)
        await model.waitUntilSettled()

        #expect(model.isStale)
        #expect(model.headSHA == "5eed5eed")
        #expect(model.generated == first)
        #expect(factory.madeCount == 1)

        model.regenerate()
        await model.waitUntilSettled()

        #expect(!model.isStale)
        #expect(model.generated?.headSHA == "5eed5eed")
        #expect(factory.madeCount == 2)
        let newKey = GuideCacheKey(pullRequest: diff.ref.key, headSHA: "5eed5eed")
        #expect(await store.entry(for: newKey) != nil)
        // The old head's Guide is still there for that commit.
        #expect(await store.entry(for: key) != nil)
    }

    @Test func withTheAgentOffAnOutOfDateGuideCannotBeRegenerated() async throws {
        let factory = ScriptedFactory([valid])
        let older = GuideCacheKey(pullRequest: diff.ref.key, headSHA: "0ld0ld0")
        let model = try ReviewGuideModel(
            engine: .agent(makeBackend: factory.make),
            store: InMemoryGuideStore([older: sampleGuide()])
        )

        model.update(diff: diff, settings: AgentSettings(), autoStart: true)
        await model.waitUntilSettled()
        model.regenerate()
        await model.waitUntilSettled()

        #expect(model.isStale)
        #expect(model.phase == .ready)
        #expect(!model.canRegenerate)
        #expect(factory.madeCount == 0)
    }

    // MARK: Regenerate

    @Test func aFailedRegenerateKeepsTheGuideAndTheStoredOne() async throws {
        // The first generation answers well; the regeneration never does.
        let factory = ScriptedFactory([valid, invalid])
        let store = InMemoryGuideStore()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), store: store)
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await model.waitUntilSettled()
        let first = try #require(model.generated)
        let outline = model.outline
        #expect(await store.saveCount == 1)

        model.regenerate()
        #expect(model.isGenerating)
        #expect(model.generated == first)
        await model.waitUntilSettled()

        guard case let .failed(.invalidGuide(error)) = model.phase else {
            Issue.record("Expected the regeneration to fail, got \(model.phase)")
            return
        }
        #expect(!error.problems.isEmpty)
        #expect(model.generated == first)
        #expect(model.outline == outline)
        #expect(model.canRegenerate)
        #expect(factory.madeCount == 2)
        #expect(await store.saveCount == 1)
        #expect(await store.entry(for: key)?.guide == first.guide)
    }

    @Test func aSuccessfulRegenerateReplacesTheStoredGuide() async {
        let factory = ScriptedFactory([valid])
        let store = InMemoryGuideStore()
        let model = ReviewGuideModel(engine: .agent(makeBackend: factory.make), store: store)
        model.update(diff: diff, settings: GuideFixtures.activeSettings, autoStart: true)
        await model.waitUntilSettled()

        model.regenerate()
        await model.waitUntilSettled()

        #expect(model.phase == .ready)
        #expect(factory.madeCount == 2)
        #expect(await store.saveCount == 2)
        #expect(await store.count == 1)
    }

    // MARK: Store

    @Test func theFileStoreFindsTheNewestGuideOfAPullRequest() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("guide-latest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(start: Date(timeIntervalSince1970: 1_800_000_000))
        let store = FileGuideStore(directory: directory, now: clock.now)
        let guide = try sampleGuide()
        let pullRequest = diff.ref.key
        let other = PullRequestKey(
            owner: pullRequest.owner,
            repo: pullRequest.repo,
            number: pullRequest.number + 10
        )

        await store.save(guide, for: GuideCacheKey(pullRequest: pullRequest, headSHA: "bbbbbbb"))
        clock.advance(60)
        await store.save(guide, for: GuideCacheKey(pullRequest: pullRequest, headSHA: "aaaaaaa"))
        clock.advance(60)
        await store.save(guide, for: GuideCacheKey(pullRequest: other, headSHA: "ccccccc"))

        let latest = try #require(await store.latest(for: pullRequest))
        #expect(latest.key.headSHA == "aaaaaaa")
        #expect(latest.savedAt == Date(timeIntervalSince1970: 1_800_000_060))
        #expect(await store.latest(for: pullRequest, schemaVersion: GuideSchema.version + 1) == nil)
        #expect(await store.latest(for: PullRequestKey(owner: "x", repo: "y", number: 1)) == nil)
    }
}

/// A clock tests move by hand.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(start: Date) {
        current = start
    }

    var now: @Sendable () -> Date {
        { [self] in lock.withLock { current } }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { current += seconds }
    }
}
