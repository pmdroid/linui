import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

struct GuideSummaryLineTests {
    @Test func theLineIsTheOverviewsFirstSentenceOnOneLine() {
        let overview = """
        Replaces last-writer-wins with vector clocks,
        so   offline edits merge. Tests cover three devices.
        """
        #expect(GuideSummary
            .oneLine(overview) == "Replaces last-writer-wins with vector clocks, so offline edits merge.")
    }

    @Test func versionNumbersAndFileNamesDontEndTheSentence() {
        #expect(
            GuideSummary.oneLine("Bumps swift-format to 0.64.7 in .swiftformat. Nothing else changes.")
                == "Bumps swift-format to 0.64.7 in .swiftformat."
        )
    }

    @Test func aLongSentenceIsClippedAtAWord() throws {
        let words = Array(repeating: "conflict", count: 40).joined(separator: " ")
        let line = try #require(GuideSummary.oneLine(words, maxLength: 60))
        #expect(line.count <= 60)
        #expect(line.hasSuffix("conflict…"))
    }

    @Test func aBlankOverviewHasNoLine() {
        #expect(GuideSummary.oneLine(" \n\t ") == nil)
    }
}

@MainActor
struct GuideSummaryCoordinatorTests {
    // MARK: The acceptance case

    @Test func aPullRequestRowShowsTheGuideOverviewAndASecondEvaluationDoesNotPromptAgain() async throws {
        let harness = try GuideSummaryHarness()

        await harness.evaluate()

        let guide = try await GuideSummaryFixtures.guide()
        let line = try #require(harness.pullRequestLine)
        #expect(line == guide.oneLineSummary)
        #expect(line.hasPrefix("Adds an optional push relay so iOS can get Linear inbox notifications"))
        #expect(!line.contains("\n"))
        #expect(line.count <= GuideSummary.maxLength)
        // The overview only: not its second sentence, no section or file.
        #expect(!line.contains("Nothing in the app uses the client yet"))
        for section in guide.sections {
            #expect(!line.contains(section.title))
        }
        #expect(!guide.paths.contains { line.contains($0) })
        // The other rows are as before.
        #expect(harness.guides.summary(for: GuideSummaryFixtures.opaquePullRequestRowID) == nil)
        #expect(harness.guides.summary(for: GuideSummaryFixtures.plainRowID) == nil)
        #expect(await harness.backend.prompts.count == 1)
        #expect(await harness.backend.prompts.first?.outputSchema == GuideSchema.outputSchema)
        // Stored under the pull request's head.
        let key = GuideCacheKey(pullRequest: GuideSummaryFixtures.pullRequest7, headSHA: pullRequest7Head)
        #expect(await harness.store.guide(for: key) == guide)

        // The next poll: the same head, so no prompt and no diff load.
        await harness.evaluate()

        #expect(harness.pullRequestLine == line)
        #expect(await harness.backend.prompts.count == 1)
        #expect(await harness.backend.sessionCount == 1)
        #expect(await harness.source.inputLoads == 1)
    }

    @Test func aGuideStoredForTheHeadNeedsNoAgent() async throws {
        let guide = try await GuideSummaryFixtures.guide()
        let key = GuideCacheKey(pullRequest: GuideSummaryFixtures.pullRequest7, headSHA: pullRequest7Head)
        let harness = try GuideSummaryHarness(store: InMemoryGuideStore([key: guide]))

        await harness.evaluate()
        await harness.evaluate()

        #expect(harness.pullRequestLine == guide.oneLineSummary)
        #expect(await harness.backend.sessionCount == 0)
        #expect(await harness.source.inputLoads == 0)
        // The head is checked once and trusted for headCheckInterval.
        #expect(await harness.source.headChecks == 1)
    }

    @Test func aRelaunchReadsTheGuideFromDisk() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("guides-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try GuideSummaryHarness(store: FileGuideStore(directory: directory))
        await first.evaluate()
        let line = try #require(first.pullRequestLine)
        #expect(await first.backend.prompts.count == 1)

        let relaunched = try GuideSummaryHarness(store: FileGuideStore(directory: directory))
        await relaunched.evaluate()

        #expect(relaunched.pullRequestLine == line)
        #expect(await relaunched.backend.sessionCount == 0)
    }

    // MARK: Agent off

    @Test(arguments: [
        AgentSettings(
            backend: .codexACP,
            isEnabled: false,
            acknowledgedPrivacyNote: AgentPrivacyNote.version
        ),
        AgentSettings(
            backend: .codexACP,
            isEnabled: true,
            acknowledgedPrivacyNote: AgentPrivacyNote.version - 1
        ),
    ])
    func withTheAgentOffRowsStayAsTheyAre(settings: AgentSettings) async throws {
        let guide = try await GuideSummaryFixtures.guide()
        let key = GuideCacheKey(pullRequest: GuideSummaryFixtures.pullRequest7, headSHA: pullRequest7Head)
        let harness = try GuideSummaryHarness(settings: settings, store: InMemoryGuideStore([key: guide]))

        await harness.evaluate()

        #expect(!harness.guides.isEnabled)
        #expect(harness.guides.summaries.isEmpty)
        #expect(await harness.backend.sessionCount == 0)
        #expect(await harness.source.headChecks == 0)
    }

    @Test func turningTheAgentOffClearsTheLines() async throws {
        let harness = try GuideSummaryHarness()
        await harness.evaluate()
        #expect(harness.pullRequestLine != nil)

        harness.guides.setGenerator(nil)

        #expect(harness.guides.summaries.isEmpty)
    }

    // MARK: Heads and failures

    @Test func aNewHeadHidesTheOldLineAndAFailedGuideIsNotAskedForAgain() async throws {
        let harness = try GuideSummaryHarness(headCheckInterval: 0)
        await harness.evaluate()
        #expect(harness.pullRequestLine != nil)

        // A push, and the agent's guides for it don't validate.
        await harness.source.setHead("b4d5e6f70000000000000000000000000000beef")
        harness.reply.current = #"{"overview": "Broken."}"#
        await harness.evaluate()

        #expect(harness.pullRequestLine == nil)
        let afterFailure = await harness.backend.prompts.count
        #expect(afterFailure == 3) // the first Guide, then a reply and its correction

        await harness.evaluate()

        #expect(harness.pullRequestLine == nil)
        #expect(await harness.backend.prompts.count == afterFailure)
    }

    @Test func whenGitHubCantSayTheRowKeepsItsLine() async throws {
        let harness = try GuideSummaryHarness(headCheckInterval: 0)
        await harness.evaluate()
        let line = try #require(harness.pullRequestLine)

        await harness.source.setHeadFails(true)
        await harness.evaluate()

        #expect(harness.pullRequestLine == line)
        #expect(await harness.backend.prompts.count == 1)
    }

    @Test func readRowsShowAStoredGuideButDontAskForOne() async throws {
        let harness = try GuideSummaryHarness(items: GuideSummaryFixtures.items(read: true))

        await harness.evaluate()

        #expect(harness.pullRequestLine == nil)
        #expect(await harness.backend.sessionCount == 0)

        let guide = try await GuideSummaryFixtures.guide()
        let key = GuideCacheKey(pullRequest: GuideSummaryFixtures.pullRequest7, headSHA: pullRequest7Head)
        await harness.store.save(guide, for: key)
        await harness.evaluate()

        #expect(harness.pullRequestLine == guide.oneLineSummary)
        #expect(await harness.backend.sessionCount == 0)
    }

    // MARK: Finding the pull request

    @Test func rowsFindTheirPullRequestThroughTheIssue() throws {
        let items = try GuideSummaryFixtures.items()
        let issue = try GuideSummaryFixtures.issue()
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })

        let linked = try #require(byID[GuideSummaryFixtures.pullRequestRowID])
        #expect(PullRequestRef(inboxItem: linked, issue: issue)?.key == GuideSummaryFixtures.pullRequest7)
        // Without cached issue detail there is no link to follow.
        #expect(PullRequestRef(inboxItem: linked, issue: nil) == nil)
        // Linear's opaque pull request id doesn't name a repository.
        let opaque = try #require(byID[GuideSummaryFixtures.opaquePullRequestRowID])
        #expect(opaque.category == .pullRequest)
        #expect(PullRequestRef(inboxItem: opaque, issue: nil) == nil)
    }
}

struct GuideStoreTests {
    @Test func fileNamesAreSafeAndCarryTheSchemaVersion() {
        let key = GuideCacheKey(
            pullRequest: PullRequestKey(owner: "PmDroid", repo: "lin ui/../x", number: 7),
            headSHA: "ABC123"
        )
        #expect(key.fileName == "pmdroid~lin_ui_.._x~7~abc123~v\(GuideSchema.version).json")
    }

    @Test func aFileStoreRoundTripsAndIgnoresOtherSchemaVersions() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("guides-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileGuideStore(directory: directory)
        let guide = try await GuideSummaryFixtures.guide()
        let key = GuideCacheKey(pullRequest: GuideSummaryFixtures.pullRequest7, headSHA: pullRequest7Head)

        #expect(await store.guide(for: key) == nil)
        await store.save(guide, for: key)

        #expect(await store.guide(for: key) == guide)
        var newer = guide
        newer.schemaVersion = GuideSchema.version + 1
        let otherVersion = GuideCacheKey(
            pullRequest: key.pullRequest,
            headSHA: key.headSHA,
            schemaVersion: GuideSchema.version + 1
        )
        await store.save(guide, for: otherVersion)
        #expect(await store.guide(for: otherVersion) == nil)
        await store.save(newer, for: otherVersion)
        #expect(await store.guide(for: otherVersion) == newer)
    }
}
