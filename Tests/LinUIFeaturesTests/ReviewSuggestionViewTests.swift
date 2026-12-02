import AppKit
import Foundation
import GitHubAPI
import LinUIAgent
@testable import LinUICore
@testable import LinUIFeatures
import SwiftUI
import Testing

/// The review suggestion card in the sample Review tab, the submit bar it
/// fills in, and the verdict icon on inbox and menu bar rows (PAS-3082).
/// The logic is in LinUIAgent and tested on Linux; these check the wiring
/// and draw the views in Light and Dark.
@MainActor
struct ReviewSuggestionViewTests {
    private let badge = ReviewSuggestionBadge(
        verdict: .approve,
        rationale: "Clean swap to clock ordering; tests cover the equal-clock path."
    )

    private func sampleSession() async throws -> (PullRequestReviewSession, PullRequestDiff) {
        let detail = try #require(SampleWorkspace.detail(forIssueID: "issue-arc-482"))
        let choice = try #require(LinkedReviewChoices(detail.linkedPullRequests).selected(nil))
        let request = try PullRequestWindowRequest(
            ref: #require(choice.ref),
            issueURL: detail.url,
            issueIdentifier: detail.identifier,
            usesSampleData: true
        )
        let session = PullRequestReviewSession(
            request: request,
            github: nil,
            linkedIssue: GuideLinkedIssue(detail)
        )
        session.composer.discardAll()
        await session.model.load()
        let diff = try #require(session.model.diff)
        return (session, diff)
    }

    @Test func theSampleReviewGetsASuggestionThatFillsInTheComposer() async throws {
        let (session, diff) = try await sampleSession()

        session.suggestion.update(diff: diff, settings: AgentSettings())
        session.suggestion.regenerate()
        await session.suggestion.waitUntilSettled()

        #expect(session.suggestion.phase == .ready)
        let suggestion = try #require(session.suggestion.suggestion)
        #expect(suggestion.verdict == .comment)
        #expect(session.composer.preferredEvent == .comment)
        #expect(session.composer.summary == suggestion.body)
        #expect(session.composer.phase == .idle)
        session.composer.discardAll()
    }

    @Test func aLiveReviewWithTheAgentOffShowsNoSuggestion() {
        let diff = PullRequestDiff(SamplePullRequest.snapshot())
        let request = PullRequestWindowRequest(
            ref: SamplePullRequest.ref,
            issueURL: nil,
            issueIdentifier: "ARC-482",
            usesSampleData: false
        )
        let session = PullRequestReviewSession(request: request, github: nil)

        session.suggestion.update(diff: diff, settings: AgentSettings())

        #expect(session.suggestion.phase == .agentOff(.disabled))
        #expect(session.suggestion.suggestion == nil)
    }

    @Test func theMenuBarRowReadsTheSuggestionOnlyWhenThereIsOne() throws {
        let item = try #require(SampleWorkspace.items.first { $0.isUnread })
        let with = MenuBarRow(item: item, projectColor: .gray, suggestion: badge, onOpen: {})
        let without = MenuBarRow(item: item, projectColor: .gray, onOpen: {})

        #expect(with.accessibilityText.hasSuffix("Suggested: Approve. \(badge.rationale)"))
        #expect(!without.accessibilityText.contains("Suggested"))
    }

    @Test(arguments: ThemeAppearance.allCases)
    func rowIconsSnapshot(appearance: ThemeAppearance) throws {
        let items = Array(SampleWorkspace.items.prefix(3))
        let badges: [ReviewSuggestionBadge] = [
            badge,
            ReviewSuggestionBadge(verdict: .comment, rationale: "One question on retries."),
            ReviewSuggestionBadge(verdict: .requestChanges, rationale: "maxRetries changes silently."),
        ]
        let view = VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { offset, item in
                InboxRow(item: item, suggestion: badges[offset])
                    .padding(.horizontal, 12)
            }
            Divider()
            MenuBarRowList(
                items: items,
                suggestions: Dictionary(uniqueKeysWithValues: zip(items.map(\.id), badges)),
                onOpen: { _ in }
            )
        }
        .frame(width: 380)
        .background(LinUITheme.list)

        let image = try Snapshot.render(
            view,
            appearance: appearance,
            name: "suggestion-row-icons-\(appearance)"
        )

        let palette = ThemePalette.palette(for: appearance)
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 2, y: 2)), palette.list))
    }

    @Test(arguments: ThemeAppearance.allCases)
    func suggestionCardSnapshot(appearance: ThemeAppearance) async throws {
        let (session, diff) = try await sampleSession()
        session.suggestion.update(diff: diff, settings: AgentSettings())
        session.suggestion.regenerate()
        await session.suggestion.waitUntilSettled()
        let view = VStack(spacing: 0) {
            ReviewSuggestionCard(model: session.suggestion, composer: session.composer, showInDiff: { _ in })
            Spacer(minLength: 0)
            ReviewSubmitBar(
                diff: diff,
                composer: session.composer,
                viewerLogin: nil,
                isSample: true,
                suggestedEvent: session.suggestion.suggestion?.verdict.event,
                onSubmitted: {}
            )
        }
        .frame(width: 960, height: 520)
        .background(LinUITheme.detail)

        let image = try Snapshot.render(
            view,
            appearance: appearance,
            name: "review-suggestion-card-\(appearance)"
        )
        session.composer.discardAll()

        let palette = ThemePalette.palette(for: appearance)
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 2, y: 2)), palette.detail))
    }
}
