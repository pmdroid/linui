import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// Counts every write to GitHub. A suggestion must never cause one: only
/// `PullRequestReviewComposer.submit`, the review bar's buttons, may.
actor RecordingSubmitter: PullRequestReviewSubmitting {
    private(set) var submissions: [ReviewSubmission] = []
    private(set) var replies = 0
    private let head: String?

    init(head: String?) {
        self.head = head
    }

    func headSHA(of _: PullRequestRef) async throws(ReviewSubmitError) -> String? {
        head
    }

    func submitReview(
        _ submission: ReviewSubmission,
        on _: PullRequestRef
    ) async throws(ReviewSubmitError) -> PullRequestReview {
        submissions.append(submission)
        return PullRequestReview(
            id: 1,
            author: GitHubUser(login: "pascal"),
            state: .commented,
            body: submission.body,
            submittedAt: nil
        )
    }

    func reply(
        _ body: String,
        toThread threadID: Int,
        on _: PullRequestRef
    ) async throws(ReviewSubmitError) -> ReviewComment {
        replies += 1
        return ReviewComment(
            id: 2,
            inReplyToID: threadID,
            path: "",
            line: nil,
            side: nil,
            author: GitHubUser(login: "pascal"),
            body: body,
            createdAt: Date()
        )
    }
}

/// A review of the sample pull request with a suggestion model, a composer
/// over a recording submitter, and a fake agent.
@MainActor
struct SuggestionHarness {
    let diff: PullRequestDiff
    let backend: FakeBackend
    let reply: GuideReply
    let store: any GuideStore
    let submitter: RecordingSubmitter
    let composer: PullRequestReviewComposer
    let model: ReviewSuggestionModel
    let saved: SavedKeys

    init(
        store: any GuideStore = InMemoryGuideStore(),
        reply text: String? = nil,
        defaults: UserDefaults = SuggestionHarness.freshDefaults()
    ) throws {
        diff = PullRequestDiff(SamplePullRequest.snapshot(now: Date(timeIntervalSince1970: 1_800_000_000)))
        let reply = try GuideReply(text ?? GuideFixtures.text("suggestion-sample-pr.json"))
        let backend = FakeBackend { _ in reply.current }
        submitter = RecordingSubmitter(head: diff.metadata.headSHA)
        composer = PullRequestReviewComposer(
            ref: diff.ref,
            store: ReviewDraftStore(defaults: defaults),
            submitter: submitter
        )
        model = ReviewSuggestionModel(
            engine: .agent(sharedBackend: { _ in backend }),
            composer: composer,
            store: store,
            marks: ReviewSuggestionApplyMarks(defaults: defaults),
            loadContext: { _, _ in
                ReviewSuggestionContext(commits: [
                    PullRequestCommit(sha: "9f3c2e1aa", message: "Resolve sync conflicts with vector clocks"),
                ])
            }
        )
        let saved = SavedKeys()
        model.onSaved = { saved.keys.append($0) }
        self.saved = saved
        self.backend = backend
        self.reply = reply
        self.store = store
    }

    static func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "suggestion-tests-\(UUID().uuidString)") ?? .standard
    }

    func open(
        _ diff: PullRequestDiff? = nil,
        settings: AgentSettings = GuideFixtures.activeSettings,
        guide: Guide? = nil,
        waitForGuide: Bool = false
    ) async {
        model.update(diff: diff ?? self.diff, settings: settings, guide: guide, waitForGuide: waitForGuide)
        await model.waitUntilSettled()
    }

    var key: GuideCacheKey {
        GuideCacheKey.suggestion(pullRequest: diff.ref.key, headSHA: diff.metadata.headSHA ?? "")
    }

    func diff(head: String) -> PullRequestDiff {
        var moved = diff
        moved.metadata.headSHA = head
        return moved
    }
}

@MainActor
final class SavedKeys {
    var keys: [GuideCacheKey] = []
}

@MainActor
struct ReviewSuggestionModelTests {
    // MARK: Opening a review

    @Test func openingAReviewMakesAStoresAndFillsInTheSuggestionWithoutSubmitting() async throws {
        let harness = try SuggestionHarness()

        await harness.open()

        #expect(harness.model.phase == .ready)
        let suggestion = try #require(harness.model.suggestion)
        #expect(suggestion.verdict == .approve)
        #expect(!harness.model.isCached)
        #expect(harness.model.suggestionHead == harness.diff.metadata.headSHA)
        // Stored next to the Guide, under the same pull request and head.
        #expect(await harness.store.suggestion(for: harness.key)?.suggestion == suggestion)
        #expect(harness.saved.keys == [harness.key])
        // The untouched composer is filled in: the body, and Approve highlighted.
        #expect(harness.composer.summary == suggestion.body)
        #expect(harness.composer.preferredEvent == .approve)
        // Inline comments wait to be accepted.
        #expect(harness.composer.draft.comments.isEmpty)
        // The prompt carried the commits and the diff's CI checks, and
        // nothing went to GitHub.
        let prompt = try #require(await harness.backend.prompts.first)
        #expect(prompt.context.contains { $0.title == "Commits" && $0.body.contains("9f3c2e1") })
        #expect(prompt.context
            .contains { $0.title == "CI checks" && $0.body.hasPrefix("Checks 14/14: 14 passed") })
        #expect(await harness.submitter.submissions.isEmpty)
        #expect(await harness.submitter.replies == 0)
        #expect(harness.composer.phase == .idle)
    }

    @Test func theNextOpenReusesTheStoredSuggestion() async throws {
        let store = InMemoryGuideStore()
        let first = try SuggestionHarness(store: store)
        await first.open()

        let second = try SuggestionHarness(store: store)
        await second.open()

        #expect(second.model.phase == .ready)
        #expect(second.model.isCached)
        #expect(second.model.suggestion == first.model.suggestion)
        #expect(await second.backend.sessionCount == 0)
        #expect(await store.suggestionSaveCount == 1)
    }

    @Test func aNewPushHidesTheOldSuggestionAndMakesOneForTheNewHead() async throws {
        let harness = try SuggestionHarness()
        await harness.open()
        #expect(await harness.backend.prompts.count == 1)

        let pushed = harness.diff(head: "b0b0b0b")
        await harness.open(pushed)

        #expect(harness.model.suggestionHead == "b0b0b0b")
        #expect(!harness.model.isCached)
        #expect(await harness.backend.prompts.count == 2)
        let newKey = GuideCacheKey.suggestion(pullRequest: pushed.ref.key, headSHA: "b0b0b0b")
        #expect(await harness.store.suggestion(for: newKey) != nil)
        // The old head's suggestion stays stored for its own head.
        #expect(await harness.store.suggestion(for: harness.key) != nil)
    }

    @Test func regenerateReplacesTheStoredSuggestion() async throws {
        let harness = try SuggestionHarness()
        await harness.open()
        harness.reply.current = """
        {"verdict": "comment", "confidence": "medium", "rationale": "One question on retries.",
         "body": "Why does maxRetries change here?", "comments": []}
        """

        harness.model.regenerate()
        await harness.model.waitUntilSettled()

        #expect(harness.model.suggestion?.verdict == .comment)
        #expect(await harness.store.suggestion(for: harness.key)?.suggestion.verdict == .comment)
        #expect(await harness.backend.prompts.count == 2)
        #expect(await harness.submitter.submissions.isEmpty)
    }

    // MARK: Agent off, failures, nothing to say

    @Test func withTheAgentOffNothingIsReadSentOrShown() async throws {
        let store = InMemoryGuideStore()
        let first = try SuggestionHarness(store: store)
        await first.open()

        let off = try SuggestionHarness(store: store)
        await off.open(settings: AgentSettings())

        #expect(off.model.phase == .agentOff(.disabled))
        #expect(off.model.suggestion == nil)
        #expect(off.composer.draft.isEmpty)
        #expect(off.composer.preferredEvent == nil)
        #expect(await off.backend.sessionCount == 0)
        #expect(!off.model.canRegenerate)
        off.model.regenerate()
        #expect(await off.backend.sessionCount == 0)
    }

    @Test func turningTheAgentOffHidesTheSuggestion() async throws {
        let harness = try SuggestionHarness()
        await harness.open()
        #expect(harness.model.suggestion != nil)

        await harness.open(settings: AgentSettings(
            isEnabled: false,
            acknowledgedPrivacyNote: AgentPrivacyNote.version
        ))

        #expect(harness.model.phase == .agentOff(.disabled))
        #expect(harness.model.suggestion == nil)
    }

    @Test func anInvalidReplyAfterTheRetryIsAFailureThatFillsNothingIn() async throws {
        let harness = try SuggestionHarness(reply: GuideFixtures.text("suggestion-invalid.json"))

        await harness.open()

        guard case .failed(.invalidSuggestion) = harness.model.phase else {
            Issue.record("Expected a failure, got \(harness.model.phase)")
            return
        }
        #expect(harness.model.suggestion == nil)
        #expect(harness.composer.draft.isEmpty)
        #expect(harness.composer.preferredEvent == nil)
        #expect(await harness.store.suggestion(for: harness.key) == nil)
        #expect(await harness.backend.prompts.count == 2)
        // Not retried on its own for the same head.
        await harness.open()
        #expect(await harness.backend.prompts.count == 2)
    }

    @Test func nothingUsefulToSayFillsNothingIn() async throws {
        let harness = try SuggestionHarness(reply: """
        {"verdict": "none", "confidence": "low", "rationale": "Patches were left out.", "body": "", "comments": []}
        """)

        await harness.open()

        #expect(harness.model.phase == .ready)
        #expect(harness.model.suggestion?.isUseful == false)
        #expect(harness.model.suggestion?.badge == nil)
        #expect(harness.composer.draft.isEmpty)
        #expect(harness.composer.preferredEvent == nil)
    }

    @Test func itWaitsForAGuideOnItsWayAndSendsIt() async throws {
        let harness = try SuggestionHarness()
        await harness.open(waitForGuide: true)
        #expect(harness.model.phase == .idle)
        #expect(await harness.backend.sessionCount == 0)

        let guide = try #require(SampleGuide.guide(for: harness.diff))
        await harness.open(guide: guide)

        let prompt = try #require(await harness.backend.prompts.first)
        #expect(prompt.context.contains { $0.title == "Guide" && $0.body.contains(guide.sections[0].title) })
    }

    // MARK: Filling in the composer

    @Test func aComposerWithTextIsNotOverwritten() async throws {
        let harness = try SuggestionHarness()
        harness.composer.summary = "My own notes."

        await harness.open()

        #expect(harness.composer.summary == "My own notes.")
        #expect(harness.composer.preferredEvent == nil)

        harness.model.apply()

        let body = try #require(harness.model.suggestion?.body)
        #expect(harness.composer.summary == "My own notes.\n\n\(body)")
        #expect(harness.composer.preferredEvent == .approve)
        #expect(await harness.submitter.submissions.isEmpty)
    }

    @Test func itFillsInOncePerHeadNotOnEveryOpen() async throws {
        let defaults = SuggestionHarness.freshDefaults()
        let store = InMemoryGuideStore()
        let first = try SuggestionHarness(store: store, defaults: defaults)
        await first.open()
        // Pascal clears it and closes the review.
        first.composer.discardAll()

        let reopened = try SuggestionHarness(store: store, defaults: defaults)
        await reopened.open()

        #expect(reopened.model.suggestion != nil)
        #expect(reopened.composer.draft.isEmpty)
        #expect(reopened.composer.preferredEvent == nil)
    }

    @Test func inlineCommentsAreAcceptedEditedAndDismissedOneByOne() async throws {
        let harness = try SuggestionHarness()
        await harness.open()
        let comments = try #require(harness.model.suggestion?.comments)
        #expect(comments.count == 2)
        let first = comments[0]
        let second = comments[1]

        harness.model.accept(first.id)

        let draft = try #require(harness.composer.draft.comments.first)
        #expect(harness.composer.draft.comments.count == 1)
        #expect(draft.path == first.path)
        #expect(draft.anchor == first.anchor)
        #expect(harness.model.state(of: first.id) == .accepted(draft.id))
        #expect(harness.model.state(of: second.id) == .pending)

        harness.model.edit(first.id, body: "Add a comment on equal clocks.")
        #expect(harness.composer.draft.comments.first?.body == "Add a comment on equal clocks.")
        #expect(harness.model.text(of: first.id) == "Add a comment on equal clocks.")

        harness.model.edit(second.id, body: "Is 5 retries intended?")
        #expect(harness.composer.draft.comments.map(\.body).last == "Is 5 retries intended?")

        harness.model.dismiss(first.id)
        #expect(harness.composer.draft.comments.count == 1)
        #expect(harness.model.state(of: first.id) == .dismissed)
        #expect(harness.model.visibleComments.map(\.id) == [second.id])
        // Accepting, editing and dismissing never reach GitHub.
        #expect(await harness.submitter.submissions.isEmpty)
        #expect(await harness.submitter.replies == 0)
    }

    @Test func onlyPressingSubmitPostsTheReview() async throws {
        let harness = try SuggestionHarness()
        await harness.open()
        let comment = try #require(harness.model.suggestion?.comments.first)
        harness.model.accept(comment.id)
        harness.model.apply()
        #expect(await harness.submitter.submissions.isEmpty)

        // Pascal changes the event and presses Comment.
        let submitted = await harness.composer.submit(.comment, against: harness.diff)

        #expect(submitted)
        let submissions = await harness.submitter.submissions
        #expect(submissions.count == 1)
        #expect(submissions.first?.event == .comment)
        #expect(submissions.first?.body == harness.model.suggestion?.body)
        #expect(submissions.first?.comments.map(\.anchor) == [comment.anchor])
        #expect(harness.composer.preferredEvent == nil)
    }
}

/// Suggestions are stored next to Guides with the same key shape.
struct ReviewSuggestionCacheTests {
    private let pullRequest = PullRequestKey(owner: "Northwind", repo: "atlas-sync", number: 1287)
    private let suggestion = ReviewSuggestion(
        verdict: .requestChanges,
        confidence: .medium,
        rationale: "maxRetries changes silently.",
        body: "Please call out the maxRetries change.",
        comments: [SuggestedReviewComment(
            id: 0,
            path: "Sources/Sync/ConflictResolver.swift",
            anchor: PatchAnchor(side: .right, line: 97),
            body: "Why 5?"
        )]
    )

    @Test func theKeyIsTheGuidesWithTheSuggestionSchemaVersion() {
        let key = GuideCacheKey.suggestion(pullRequest: pullRequest, headSHA: "4ACE5FE")
        #expect(key.pullRequest == pullRequest)
        #expect(key.schemaVersion == ReviewSuggestionSchema.version)
        #expect(key.suggestionFileName == "northwind~atlas-sync~1287~4ace5fe~v1.suggestion.json")
        #expect(key.fileName == "northwind~atlas-sync~1287~4ace5fe~v1.json")
    }

    @Test func theSameHeadHitsAndANewHeadMisses() async {
        let store = InMemoryGuideStore()
        let key = GuideCacheKey.suggestion(pullRequest: pullRequest, headSHA: "4ace5fe")
        await store.saveSuggestion(suggestion, for: key)

        #expect(await store.suggestion(for: key)?.suggestion == suggestion)
        #expect(await store.suggestion(for: .suggestion(pullRequest: pullRequest, headSHA: "b0b0b0b")) == nil)
        let otherVersion = GuideCacheKey(pullRequest: pullRequest, headSHA: "4ace5fe", schemaVersion: 99)
        #expect(await store.suggestion(for: otherVersion) == nil)
    }

    @Test func aFileStoreKeepsSuggestionsBesideGuidesAcrossLaunches() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("suggestions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = GuideCacheKey.suggestion(pullRequest: pullRequest, headSHA: "4ace5fe")

        await FileGuideStore(directory: directory).saveSuggestion(suggestion, for: key)
        let relaunched = FileGuideStore(directory: directory)

        #expect(await relaunched.suggestion(for: key)?.suggestion == suggestion)
        #expect(await relaunched
            .suggestion(for: .suggestion(pullRequest: pullRequest, headSHA: "b0b0b0b")) == nil)
        // A suggestion file is never read as a Guide.
        #expect(await relaunched.latest(for: pullRequest) == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names == [key.suggestionFileName])
    }
}
