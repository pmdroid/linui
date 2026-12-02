import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// The verdict icon on inbox rows (and, through the same coordinator, the
/// menu bar popover): only for a pull request row whose current head has a
/// cached suggestion, and only while the agent is on (PAS-3082).
@MainActor
struct ReviewSuggestionBadgeTests {
    private let rationale = "Clean swap to clock ordering; tests cover the equal-clock path."

    private func suggestion(_ verdict: ReviewVerdict) -> ReviewSuggestion {
        let comments = verdict == .approve ? [] : [SuggestedReviewComment(
            id: 0,
            path: "Sources/Sync/ConflictResolver.swift",
            anchor: PatchAnchor(side: .right, line: 47),
            body: "Check the equal-clock path.",
            severity: verdict == .requestChanges ? .blocking : .question
        )]
        return ReviewSuggestion(
            confidence: .high,
            rationale: rationale,
            body: "Review summary.",
            comments: comments
        )
    }

    private func store(
        _ verdict: ReviewVerdict,
        head: String = pullRequest7Head
    ) async -> InMemoryReviewSuggestionStore {
        let store = InMemoryReviewSuggestionStore()
        await store.saveSuggestion(
            suggestion(verdict),
            for: ReviewSuggestionCacheKey(pullRequest: GuideSummaryFixtures.pullRequest7, headSHA: head)
        )
        return store
    }

    @Test(arguments: [
        (ReviewVerdict.approve, "checkmark.circle"),
        (.comment, "text.bubble"),
        (.requestChanges, "exclamationmark.triangle"),
    ])
    func aPullRequestRowWithACachedSuggestionShowsItsVerdict(
        verdict: ReviewVerdict,
        symbol: String
    ) async throws {
        let harness = try await GuideSummaryHarness(suggestionStore: store(verdict))

        await harness.evaluate()

        let badge = try #require(harness.guides.badge(for: GuideSummaryFixtures.pullRequestRowID))
        #expect(badge.verdict == verdict)
        #expect(badge.symbolName == symbol)
        #expect(badge.help == rationale)
        #expect(badge.accessibilityLabel == "Suggested: \(verdict.title). \(rationale)")
        // Rows that aren't about a pull request LinUI can resolve stay as they are.
        #expect(harness.guides.badge(for: GuideSummaryFixtures.plainRowID) == nil)
        #expect(harness.guides.badge(for: GuideSummaryFixtures.opaquePullRequestRowID) == nil)
    }

    @Test func aSuggestionForAnOlderHeadShowsNoIcon() async throws {
        let harness = try await GuideSummaryHarness(suggestionStore: store(.approve, head: "0ld0ld0"))

        await harness.evaluate()

        #expect(harness.guides.badges.isEmpty)
    }

    @Test func aNewPushRemovesTheIcon() async throws {
        let harness = try await GuideSummaryHarness(suggestionStore: store(.approve), headCheckInterval: 0)
        await harness.evaluate()
        #expect(harness.guides.badge(for: GuideSummaryFixtures.pullRequestRowID) != nil)

        await harness.source.setHead("b0b0b0b")
        await harness.evaluate()

        #expect(harness.guides.badge(for: GuideSummaryFixtures.pullRequestRowID) == nil)
    }

    @Test func withTheAgentOffNoRowHasAnIcon() async throws {
        let off = AgentSettings(
            backend: .codexACP,
            isEnabled: false,
            acknowledgedPrivacyNote: AgentPrivacyNote.version
        )
        let harness = try await GuideSummaryHarness(settings: off, suggestionStore: store(.approve))

        await harness.evaluate()

        #expect(harness.guides.badges.isEmpty)
        #expect(await harness.source.headChecks == 0)
    }

    @Test func turningTheAgentOffClearsTheIcons() async throws {
        let harness = try await GuideSummaryHarness(suggestionStore: store(.approve))
        await harness.evaluate()
        #expect(!harness.guides.badges.isEmpty)

        harness.guides.setGenerator(nil)

        #expect(harness.guides.badges.isEmpty)
    }

    @Test func aSuggestionSavedInTheReviewPaneShowsAtOnce() async throws {
        let store = InMemoryReviewSuggestionStore()
        let harness = try GuideSummaryHarness(suggestionStore: store)
        await harness.evaluate()
        #expect(harness.guides.badges.isEmpty)

        // The Review pane loaded a newer head than the inbox last checked.
        await harness.source.setHead("c0ffee0")
        let key = ReviewSuggestionCacheKey(pullRequest: GuideSummaryFixtures.pullRequest7, headSHA: "c0ffee0")
        await store.saveSuggestion(suggestion(.requestChanges), for: key)
        harness.guides.suggestionSaved(for: key)
        await harness.guides.waitUntilIdle()

        #expect(harness.guides.badge(for: GuideSummaryFixtures.pullRequestRowID)?.verdict == .requestChanges)
        // The inbox never asks the agent for a suggestion itself.
        let prompts = await harness.backend.prompts
        #expect(!prompts.contains { $0.outputSchema == ReviewSuggestionSchema.outputSchema })
    }
}
