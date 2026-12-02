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

    @Test func schemaVersionTwoRequiresSeverityAndAllowsAnOmittedSummary() {
        #expect(ReviewSuggestionSchema.version == 2)
        let schema = ReviewSuggestionSchema.outputSchema
        #expect(schema["required"] == ["confidence", "rationale", "body", "comments"])
        let comment = schema["properties"]?["comments"]?["items"]
        #expect(comment?["required"] == ["path", "body", "severity"])
        #expect(comment?["properties"]?["severity"]?["enum"] == ["blocking", "should_fix", "question", "nit"])
        #expect(comment?["properties"]?["summary"]?["type"] == "string")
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
            SuggestionFixtures.json("suggestion-sample-pr.json"),
            diff: diff
        )

        #expect(suggestion.verdict == .comment)
        #expect(suggestion.confidence == .high)
        #expect(suggestion.rationale.hasPrefix("The concurrent path merges both edits"))
        #expect(suggestion.body.hasPrefix("Looks right."))
        #expect(suggestion.comments.map(\.anchor) == [
            PatchAnchor(side: .right, line: 47),
            PatchAnchor(side: .right, line: 97),
        ])
        #expect(suggestion.droppedComments == 0)
        #expect(suggestion.badge == ReviewSuggestionBadge(verdict: .comment, rationale: suggestion.rationale))
        #expect(suggestion.comments.first?.caption == "ConflictResolver.swift:47")
        // The sample workspace's built-in suggestion is the same JSON.
        #expect(SampleReviewSuggestion.suggestion(for: diff) == suggestion)
    }

    @Test func aReplyThatBreaksTheSchemaIsRejectedWhole() throws {
        let invalid = try SuggestionFixtures.json("suggestion-invalid.json")
        do throws(ReviewSuggestionValidationError) {
            _ = try ReviewSuggestionValidator.validate(invalid, diff: diff)
            Issue.record("Expected the reply to be rejected")
        } catch {
            let problems = error.problems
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

    @Test func unclassifiedCommentsSurviveALegacyVerdict() throws {
        let long = String(repeating: "x", count: 160)
        let suggestion = try ReviewSuggestionValidator.validate([
            "verdict": "none",
            "confidence": "low",
            "rationale": "Two notes on the merge.",
            "body": "",
            "comments": [
                ["path": .string(resolver), "line": 47, "body": "First line.\nMore detail."],
                ["path": .string(resolver), "line": 97, "severity": "urgent", "body": .string(long)],
            ],
        ], diff: diff)

        #expect(suggestion.verdict == .comment)
        #expect(suggestion.badge.verdict == .comment)
        #expect(suggestion.comments.map(\.severity) == [.other, .other])
        #expect(suggestion.comments.first?.displaySummary == "First line.")
        #expect(suggestion.comments.last?.displaySummary.count == ReviewSuggestionSchema.maxSummaryLength)
        #expect(suggestion.comments.last?.body == long)
    }

    @Test func sectionsFollowSeverityThenDiffOrderAndLine() {
        let path = "A.swift"
        let comments = [
            comment(0, path: path, line: 7, severity: .blocking),
            comment(1, path: resolver, line: 97, severity: .blocking),
            comment(2, path: resolver, line: 47, severity: .blocking),
            comment(3, path: path, line: 1, severity: .other),
            comment(4, path: path, line: 2, severity: .question),
            comment(5, path: path, line: 3, severity: .nit),
        ]
        let sections = ReviewSuggestionSection.grouped(comments, fileOrder: [resolver, path])
        #expect(sections.map(\.severity) == [.blocking, .question, .nit, .other])
        #expect(sections.map { $0.comments.map(\.id) } == [[2, 1, 0], [4], [5], [3]])
        #expect(sections.map(\.severity.startsExpanded) == [true, true, false, false])
    }

    @Test(arguments: ReviewCommentSeverity.allCases)
    func verdictComesFromSeverity(_ severity: ReviewCommentSeverity) {
        let note = comment(0, path: resolver, line: 47, severity: severity)
        let suggestion = ReviewSuggestion(
            confidence: .high,
            rationale: "One finding.",
            body: "",
            comments: [note]
        )
        #expect(suggestion.verdict == (severity == .blocking ? .requestChanges : .comment))
    }

    private func comment(
        _ id: Int,
        path: String,
        line: Int,
        severity: ReviewCommentSeverity
    ) -> SuggestedReviewComment {
        SuggestedReviewComment(
            id: id,
            path: path,
            anchor: PatchAnchor(side: .right, line: line),
            body: "A finding",
            severity: severity
        )
    }

    @Test func aStoredVersionOneSuggestionDerivesItsVerdictWhenDecoded() throws {
        let data = Data("""
        {
          "schemaVersion": 1,
          "verdict": "request_changes",
          "confidence": "high",
          "rationale": "One note.",
          "body": "Check retries.",
          "droppedComments": 0,
          "comments": [{"id": 0, "path": "\(resolver)", "side": "RIGHT", "line": 97, "body": "Why five?"}]
        }
        """.utf8)
        let suggestion = try JSONDecoder().decode(ReviewSuggestion.self, from: data)
        #expect(suggestion.schemaVersion == 1)
        #expect(suggestion.verdict == .comment)
        #expect(suggestion.comments.first?.severity == .other)
    }

    @Test func diffJumpResolvesBothSidesInUnifiedAndSplitLayout() throws {
        let file = try #require(diff.files.first { $0.id == resolver })
        for layout in DiffLayout.allCases {
            for anchor in [PatchAnchor(side: .left, line: 42), PatchAnchor(side: .right, line: 47)] {
                let rowID = try #require(file.rowID(for: anchor, layout: layout))
                let row = try #require(file.rows(for: layout).first { $0.id == rowID })
                switch row.content {
                case let .line(line):
                    #expect(line.anchors.contains(anchor))
                case let .pair(left, right):
                    let line = anchor.side == .left ? left : right
                    #expect(line?.anchors.contains(anchor) == true)
                default:
                    Issue.record("Expected a patch line")
                }
            }
        }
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

        #expect(suggestion.verdict == .approve)
        #expect(suggestion.rationale.count == ReviewSuggestionSchema.maxRationaleLength)
        #expect(suggestion.body == "Question below.")
    }

    // MARK: Anchoring

    @Test func commentsKeepTheirLineOrAreDroppedNeverMoved() throws {
        let suggestion = try ReviewSuggestionValidator.validate(
            SuggestionFixtures.json("suggestion-unanchored.json"),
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
            SuggestionFixtures.json("suggestion-unanchored.json"),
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

    @Test func thePromptCarriesChecksReviewsAndANumberedPatch() throws {
        var diff = diff
        diff.checks = PullRequestChecks(total: 3, passed: 1, failed: 1)
        let input = ReviewSuggestionInput(
            diff: diff,
            commits: [PullRequestCommit(
                sha: "9f3c2e1aa",
                message: "Resolve sync conflicts with vector clocks"
            )],
            issue: ReviewLinkedIssue(
                identifier: "ARC-482",
                title: "Sync conflicts drop offline edits",
                description: ""
            )
        )

        let prompt = ReviewSuggestionPrompt.prompt(for: input)

        #expect(prompt.outputSchema == ReviewSuggestionSchema.outputSchema)
        let titles = prompt.context.map(\.title)
        #expect(titles.prefix(6) == [
            "Pull request", "Linked Linear issue", "Commits", "CI checks",
            "Existing reviews", "Existing review comments",
        ])
        let byTitle = Dictionary(
            prompt.context.map { ($0.title, $0.body) },
            uniquingKeysWith: { first, _ in first }
        )
        #expect(byTitle["CI checks"] == "Checks 1/3 · 1 failing: 1 passed, 1 failed, 1 still running, "
            + "of 3 check runs on the head commit.")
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
            SuggestionFixtures.text("suggestion-invalid.json"),
            SuggestionFixtures.text("suggestion-sample-pr.json"),
        ])
        let generator = ReviewSuggestionGenerator(
            settings: SuggestionFixtures.activeSettings,
            backend: backend
        )

        let result = await generator.generate(ReviewSuggestionInput(diff: diff))

        guard case let .ready(suggestion) = result else {
            Issue.record("Expected a suggestion, got \(result)")
            return
        }
        #expect(suggestion.verdict == .comment)
        let prompts = await backend.prompts
        #expect(prompts.count == 2)
        #expect(await backend.sessionCount == 1)
        let correction = try #require(prompts.last)
        #expect(correction.context.isEmpty)
        #expect(correction.outputSchema == ReviewSuggestionSchema.outputSchema)
        #expect(correction.instructions.contains("comments[0].line"))
    }

    @Test func repliesThatStayInvalidFailWithNoPartialSuggestion() async throws {
        let backend = try backend([SuggestionFixtures.text("suggestion-invalid.json")])
        let generator = ReviewSuggestionGenerator(
            settings: SuggestionFixtures.activeSettings,
            backend: backend
        )

        let result = await generator.generate(ReviewSuggestionInput(diff: diff))

        guard case let .failed(.invalidSuggestion(error)) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(!error.problems.isEmpty)
        #expect(await backend.prompts.count == 2)
    }

    @Test func markdownLocationsAreRecoveredAsOther() async {
        let backend = backend(["""
        Findings:
        - `ConflictResolver.swift:97`: Why five?
          Does this change the retry budget?
        - What replaces this? (`\(resolver):L42`)
        """])
        let generator = ReviewSuggestionGenerator(
            settings: SuggestionFixtures.activeSettings,
            backend: backend
        )
        let result = await generator.generate(ReviewSuggestionInput(diff: diff))

        guard case let .ready(suggestion) = result else {
            Issue.record("Expected recovered comments, got \(result)")
            return
        }
        #expect(suggestion.verdict == .comment)
        #expect(suggestion.comments.map(\.severity) == [.other, .other])
        #expect(suggestion.comments.map(\.caption) == [
            "ConflictResolver.swift:97",
            "ConflictResolver.swift:L42",
        ])
        #expect(suggestion.comments.first?.body.contains("Does this change the retry budget?") == true)
        #expect(await backend.prompts.count == 1)
    }

    @Test func aReplyThatIsntJSONGetsTheSameOneRetry() async {
        let backend = backend(["Sure! I'd approve this.", "Still not JSON."])
        let generator = ReviewSuggestionGenerator(
            settings: SuggestionFixtures.activeSettings,
            backend: backend
        )

        let result = await generator.generate(ReviewSuggestionInput(diff: diff))

        #expect(result ==
            .failed(.invalidSuggestion(ReviewSuggestionValidationError(problems: [.notAnObject]))))
        #expect(await backend.prompts.count == 2)
    }

    @Test(arguments: [
        (AgentSettings(), AgentOffReason.disabled),
        (
            AgentSettings(isEnabled: true, acknowledgedPrivacyNote: AgentPrivacyNote.version - 1),
            .privacyNoteNotAcknowledged
        ),
    ])
    func withTheAgentOffNothingIsSent(settings: AgentSettings, reason: AgentOffReason) async {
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
