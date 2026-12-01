import Foundation
import GitHubAPI
@testable import LinUIAgent
import Testing

/// The review suggestion schema, its checks against the diff (anchoring),
/// the prompt, and generation with one correction (PAS-3082).
struct ReviewSuggestionTests {
    private let diff = PullRequestDiff(SamplePullRequest
        .snapshot(now: Date(timeIntervalSince1970: 1_800_000_000)))
    private let resolver = "Sources/Sync/ConflictResolver.swift"

    private func backend(_ answers: [String]) -> FakeBackend {
        let queue = SuggestionAnswers(answers)
        return FakeBackend { _ in queue.next() }
    }

    // MARK: Schema

    @Test func theSchemaIsVersionedAndNamesEveryVerdict() {
        #expect(ReviewSuggestionSchema.version == 1)
        let schema = ReviewSuggestionSchema.outputSchema
        #expect(schema["required"] == ["verdict", "confidence", "rationale", "body", "comments"])
        #expect(schema["properties"]?["verdict"]?["enum"] == [
            "approve",
            "comment",
            "request_changes",
            "none",
        ])
        #expect(schema["properties"]?["confidence"]?["enum"] == ["low", "medium", "high"])
        #expect(schema["additionalProperties"] == false)
    }

    @Test func theVerdictsMapToTheReviewBarAndTheirIcons() {
        #expect(ReviewVerdict.approve.event == .approve)
        #expect(ReviewVerdict.comment.event == .comment)
        #expect(ReviewVerdict.requestChanges.event == .requestChanges)
        #expect(ReviewVerdict.approve.symbolName == "checkmark.circle")
        #expect(ReviewVerdict.comment.symbolName == "text.bubble")
        #expect(ReviewVerdict.requestChanges.symbolName == "exclamationmark.triangle")
    }

    @Test func aValidReplyBecomesASuggestion() throws {
        let suggestion = try ReviewSuggestionValidator.validate(
            GuideFixtures.json("suggestion-sample-pr.json"),
            diff: diff
        )

        #expect(suggestion.verdict == .approve)
        #expect(suggestion.confidence == .high)
        #expect(suggestion.rationale.hasPrefix("Clean swap to clock ordering"))
        #expect(suggestion.body.hasPrefix("Looks right."))
        #expect(suggestion.comments.map(\.anchor) == [
            PatchAnchor(side: .right, line: 47),
            PatchAnchor(side: .right, line: 97),
        ])
        #expect(suggestion.droppedComments == 0)
        #expect(suggestion.badge == ReviewSuggestionBadge(verdict: .approve, rationale: suggestion.rationale))
        #expect(suggestion.comments.first?.caption == "ConflictResolver.swift:47")
        // The sample workspace's built-in suggestion is the same JSON.
        #expect(SampleReviewSuggestion.suggestion(for: diff) == suggestion)
    }

    @Test func aReplyThatBreaksTheSchemaIsRejectedWhole() throws {
        let invalid = try GuideFixtures.json("suggestion-invalid.json")
        do throws(ReviewSuggestionValidationError) {
            _ = try ReviewSuggestionValidator.validate(invalid, diff: diff)
            Issue.record("Expected the reply to be rejected")
        } catch {
            let problems = error.problems
            #expect(problems.contains(.unknownValue(
                field: "verdict",
                value: "merge it",
                allowed: ReviewSuggestionSchema.verdicts
            )))
            #expect(problems.contains(.wrongType(
                field: "comments[0].line",
                expected: "a whole number from 1"
            )))
            #expect(problems.contains(.missingField("comments[1].path")))
            #expect(problems.contains(.missingField("comments[1].body")))
        }
        #expect(throws: ReviewSuggestionValidationError(problems: [.notAnObject])) {
            try ReviewSuggestionValidator.validate(["a", "b"], diff: diff)
        }
    }

    @Test func noneIsAValidEmptySuggestion() throws {
        let suggestion = try ReviewSuggestionValidator.validate([
            "verdict": "none",
            "confidence": "low",
            "rationale": "The patches were left out.",
            "body": "",
            "comments": [["path": .string(resolver), "line": 47, "body": "ignored"]],
        ], diff: diff)

        #expect(suggestion.verdict == nil)
        #expect(!suggestion.isUseful)
        #expect(suggestion.badge == nil)
        #expect(suggestion.body.isEmpty)
        #expect(suggestion.comments.isEmpty)
    }

    @Test func textIsTrimmedAndClipped() throws {
        let long = String(repeating: "word ", count: 200)
        let suggestion = try ReviewSuggestionValidator.validate([
            "verdict": " Comment ",
            "confidence": "medium",
            "rationale": .string("  \(long)"),
            "body": "  Question below.  ",
            "comments": [],
        ], diff: diff)

        #expect(suggestion.verdict == .comment)
        #expect(suggestion.rationale.count == ReviewSuggestionSchema.maxRationaleLength)
        #expect(suggestion.body == "Question below.")
    }

    // MARK: Anchoring

    @Test func commentsKeepTheirLineOrAreDroppedNeverMoved() throws {
        let suggestion = try ReviewSuggestionValidator.validate(
            GuideFixtures.json("suggestion-unanchored.json"),
            diff: diff
        )

        // RIGHT 97 (the default side), LEFT 42 (a removed line), and hunk 1's
        // first changed line (the removed maxRetries = 3, LEFT 91).
        #expect(suggestion.comments.map(\.anchor) == [
            PatchAnchor(side: .right, line: 97),
            PatchAnchor(side: .left, line: 42),
            PatchAnchor(side: .left, line: 91),
        ])
        #expect(suggestion.comments.allSatisfy { $0.path == resolver })
        #expect(suggestion.comments.map(\.id) == [0, 1, 2])
        // A line outside the diff, a file that didn't change, a hunk the file
        // doesn't have, and a comment with neither line nor hunk.
        #expect(suggestion.droppedComments == 4)
        #expect(suggestion.verdict == .requestChanges)
    }

    @Test func everyKeptCommentIsOnALineTheDiffShows() throws {
        let suggestion = try ReviewSuggestionValidator.validate(
            GuideFixtures.json("suggestion-unanchored.json"),
            diff: diff
        )
        let drafts = suggestion.comments.map { DraftReviewComment(
            path: $0.path,
            anchor: $0.anchor,
            body: $0.body
        ) }
        #expect(diff.unplacedComments(drafts).isEmpty)
    }

    @Test func aLineOnTheWrongSideIsDropped() throws {
        // Line 52 exists on the new side only: the old side of that hunk ends at 49.
        let suggestion = try ReviewSuggestionValidator.validate([
            "verdict": "comment",
            "confidence": "low",
            "rationale": "One question.",
            "body": "One question inline.",
            "comments": [["path": .string(resolver), "line": 52, "side": "LEFT", "body": "?"]],
        ], diff: diff)

        #expect(suggestion.comments.isEmpty)
        #expect(suggestion.droppedComments == 1)
    }

    // MARK: Prompt

    @Test func thePromptCarriesTheGuideChecksReviewsAndANumberedPatch() throws {
        let guide = try #require(SampleGuide.guide(for: diff))
        var diff = diff
        diff.checks = PullRequestChecks(total: 3, passed: 1, failed: 1)
        let input = ReviewSuggestionInput(
            diff: diff,
            commits: [PullRequestCommit(
                sha: "9f3c2e1aa",
                message: "Resolve sync conflicts with vector clocks"
            )],
            issue: GuideLinkedIssue(
                identifier: "ARC-482",
                title: "Sync conflicts drop offline edits",
                description: ""
            ),
            guide: guide
        )

        let prompt = ReviewSuggestionPrompt.prompt(for: input)

        #expect(prompt.outputSchema == ReviewSuggestionSchema.outputSchema)
        let titles = prompt.context.map(\.title)
        #expect(titles.prefix(7) == [
            "Pull request", "Linked Linear issue", "Commits", "CI checks", "Guide",
            "Existing reviews", "Existing review comments",
        ])
        let byTitle = Dictionary(
            prompt.context.map { ($0.title, $0.body) },
            uniquingKeysWith: { first, _ in first }
        )
        #expect(byTitle["CI checks"] == "Checks 1/3 · 1 failing: 1 passed, 1 failed, 1 still running, "
            + "of 3 check runs on the head commit.")
        #expect(byTitle["Guide"]?.contains(guide.sections[0].title) == true)
        #expect(byTitle["Existing review comments"]?
            .contains("Does `.concurrent` also cover equal clocks from two devices?") == true)
        let file = try #require(byTitle["File \(resolver)"])
        #expect(file.contains("R47 +        case .concurrent:"))
        #expect(file.contains("L42 -        // Last writer wins."))
        #expect(file.contains("hunk 1: @@ -90,3 +96,3 @@"))
        // No tokens or credentials in anything sent.
        #expect(!prompt.text.lowercased().contains("bearer"))
        #expect(!prompt.text.contains("ghu_"))
    }

    // MARK: Generating

    @Test func anInvalidReplyGetsOneCorrectionThenSucceeds() async throws {
        let backend = try backend([
            GuideFixtures.text("suggestion-invalid.json"),
            GuideFixtures.text("suggestion-sample-pr.json"),
        ])
        let generator = ReviewSuggestionGenerator(settings: GuideFixtures.activeSettings, backend: backend)

        let result = await generator.generate(ReviewSuggestionInput(diff: diff))

        guard case let .ready(suggestion) = result else {
            Issue.record("Expected a suggestion, got \(result)")
            return
        }
        #expect(suggestion.verdict == .approve)
        let prompts = await backend.prompts
        #expect(prompts.count == 2)
        #expect(await backend.sessionCount == 1)
        let correction = try #require(prompts.last)
        #expect(correction.context.isEmpty)
        #expect(correction.outputSchema == ReviewSuggestionSchema.outputSchema)
        #expect(correction.instructions.contains("verdict is \"merge it\""))
    }

    @Test func repliesThatStayInvalidFailWithNoPartialSuggestion() async throws {
        let backend = try backend([GuideFixtures.text("suggestion-invalid.json")])
        let generator = ReviewSuggestionGenerator(settings: GuideFixtures.activeSettings, backend: backend)

        let result = await generator.generate(ReviewSuggestionInput(diff: diff))

        guard case let .failed(.invalidSuggestion(error)) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(!error.problems.isEmpty)
        #expect(await backend.prompts.count == 2)
    }

    @Test func aReplyThatIsntJSONGetsTheSameOneRetry() async {
        let backend = backend(["Sure! I'd approve this.", "Still not JSON."])
        let generator = ReviewSuggestionGenerator(settings: GuideFixtures.activeSettings, backend: backend)

        let result = await generator.generate(ReviewSuggestionInput(diff: diff))

        #expect(result ==
            .failed(.invalidSuggestion(ReviewSuggestionValidationError(problems: [.notAnObject]))))
        #expect(await backend.prompts.count == 2)
    }

    @Test(arguments: [
        (AgentSettings(), GuideAgentOffReason.disabled),
        (
            AgentSettings(isEnabled: true, acknowledgedPrivacyNote: AgentPrivacyNote.version - 1),
            .privacyNoteNotAcknowledged
        ),
    ])
    func withTheAgentOffNothingIsSent(settings: AgentSettings, reason: GuideAgentOffReason) async {
        let backend = backend(["{}"])
        let generator = ReviewSuggestionGenerator(settings: settings, backend: backend)

        #expect(await generator.generate(ReviewSuggestionInput(diff: diff)) == .agentOff(reason))
        #expect(await backend.sessionCount == 0)
        #expect(await backend.prompts.isEmpty)
    }

    @Test func thePrivacyNoteCoversReviewCommentsAndChecks() {
        #expect(AgentPrivacyNote.version == 3)
        #expect(AgentPrivacyNote.text.contains("review comments"))
        #expect(AgentPrivacyNote.text.contains("CI check results"))
        #expect(AgentPrivacyNote.text.contains("never gets your Linear or GitHub tokens"))
    }
}

/// Answers prompts in turn from a list, repeating the last answer.
private final class SuggestionAnswers: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: [String]

    init(_ answers: [String]) {
        remaining = answers
    }

    func next() -> String {
        lock.withLock {
            remaining.count > 1 ? remaining.removeFirst() : remaining.first ?? ""
        }
    }
}
