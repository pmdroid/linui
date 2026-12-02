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
    let store: any ReviewSuggestionStore
    let submitter: RecordingSubmitter
    let composer: PullRequestReviewComposer
    let model: ReviewSuggestionModel
    let saved: SavedKeys

    init(
        store: any ReviewSuggestionStore = InMemoryReviewSuggestionStore(),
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
        ask: Bool = true
    ) async {
        model.update(diff: diff ?? self.diff, settings: settings)
        await model.waitUntilSettled()
        if ask, model.phase == .idle {
            model.regenerate()
        }
        await model.waitUntilSettled()
    }

    var key: ReviewSuggestionCacheKey {
        ReviewSuggestionCacheKey(pullRequest: diff.ref.key, headSHA: diff.metadata.headSHA ?? "")
    }

    func diff(head: String) -> PullRequestDiff {
        var moved = diff
        moved.metadata.headSHA = head
        return moved
    }
}

@MainActor
final class SavedKeys {
    var keys: [ReviewSuggestionCacheKey] = []
}

@MainActor
struct ReviewSuggestionModelTests {
    // MARK: Opening a review

    @Test func openingAReviewMakesAStoresAndFillsInTheSuggestionWithoutSubmitting() async throws {
        let harness = try SuggestionHarness()

        await harness.open()

        #expect(harness.model.phase == .ready)
        let suggestion = try #require(harness.model.suggestion)
        #expect(suggestion.verdict == .comment)
        #expect(!harness.model.isCached)
        #expect(harness.model.suggestionHead == harness.diff.metadata.headSHA)
        // Stored next to the Guide, under the same pull request and head.
        #expect(await harness.store.suggestion(for: harness.key)?.suggestion == suggestion)
        #expect(harness.saved.keys == [harness.key])
        // The untouched composer is filled in: the body, and Comment highlighted.
        #expect(harness.composer.summary == suggestion.body)
        #expect(harness.composer.preferredEvent == .comment)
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
        let store = InMemoryReviewSuggestionStore()
        let first = try SuggestionHarness(store: store)
        await first.open()

        let second = try SuggestionHarness(store: store)
        await second.open(ask: false)

        #expect(second.model.phase == .ready)
        #expect(second.model.isCached)
        #expect(second.model.suggestion == first.model.suggestion)
        #expect(await second.backend.sessionCount == 0)
        #expect(await store.suggestionSaveCount == 1)
    }

    @Test func aNewPushHidesTheOldSuggestionUntilAskedAgain() async throws {
        let harness = try SuggestionHarness()
        await harness.open()
        #expect(await harness.backend.prompts.count == 1)

        let pushed = harness.diff(head: "b0b0b0b")
        await harness.open(pushed, ask: false)
        #expect(harness.model.suggestion == nil)
        #expect(await harness.backend.prompts.count == 1)
        await harness.open(pushed)

        #expect(harness.model.suggestionHead == "b0b0b0b")
        #expect(!harness.model.isCached)
        #expect(await harness.backend.prompts.count == 2)
        let newKey = ReviewSuggestionCacheKey(pullRequest: pushed.ref.key, headSHA: "b0b0b0b")
        #expect(await harness.store.suggestion(for: newKey) != nil)
        // The old head's suggestion stays stored for its own head.
        #expect(await harness.store.suggestion(for: harness.key) != nil)
    }

    @Test func regenerateReplacesTheStoredSuggestion() async throws {
        let harness = try SuggestionHarness()
        await harness.open()
        harness.reply.current = """
        {"verdict": "comment", "confidence": "medium", "rationale": "One question on retries.",
         "body": "Why does maxRetries change here?", "comments": [
           {"path": "Sources/Sync/ConflictResolver.swift", "line": 97, "severity": "blocking", "body": "Why five?"}
         ]}
        """

        harness.model.regenerate()
        await harness.model.waitUntilSettled()

        #expect(harness.model.suggestion?.verdict == .requestChanges)
        #expect(await harness.store.suggestion(for: harness.key)?.suggestion.verdict == .requestChanges)
        #expect(harness.composer.preferredEvent == .requestChanges)
        #expect(await harness.backend.prompts.count == 2)
        #expect(await harness.submitter.submissions.isEmpty)
    }

    // MARK: Agent off, failures, nothing to say

    @Test func withTheAgentOffNothingIsReadSentOrShown() async throws {
        let store = InMemoryReviewSuggestionStore()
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

    @Test func anEmptyLegacyReplyHighlightsApprove() async throws {
        let harness = try SuggestionHarness(reply: """
        {"verdict": "none", "confidence": "low", "rationale": "Patches were left out.", "body": "", "comments": []}
        """)

        await harness.open()

        #expect(harness.model.phase == .ready)
        #expect(harness.model.suggestion?.verdict == .approve)
        #expect(harness.model.suggestion?.badge.verdict == .approve)
        #expect(harness.composer.summary.isEmpty)
        #expect(harness.composer.preferredEvent == .approve)
    }

    @Test func aCacheMissWaitsForAskCodex() async throws {
        let harness = try SuggestionHarness()
        await harness.open(ask: false)
        #expect(harness.model.phase == .idle)
        #expect(harness.model.suggestion == nil)
        #expect(await harness.backend.sessionCount == 0)

        harness.model.regenerate()
        #expect(harness.model.phase == .generating)
        #expect(harness.model.suggestion == nil)
        await harness.model.waitUntilSettled()
        #expect(harness.model.phase == .ready)
        #expect(await harness.backend.sessionCount == 1)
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
        #expect(harness.composer.preferredEvent == .comment)
        #expect(await harness.submitter.submissions.isEmpty)
    }

    @Test func itFillsInOncePerHeadNotOnEveryOpen() async throws {
        let defaults = SuggestionHarness.freshDefaults()
        let store = InMemoryReviewSuggestionStore()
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
