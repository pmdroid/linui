import AppKit
import Foundation
import GitHubAPI
import LinUIAgent
@testable import LinUICore
@testable import LinUIFeatures
import SwiftUI
import Testing

/// A pull request notification opens the pull request in the detail column
/// (PAS-3080): a one-line banner above the same inline review as an issue's
/// Review tab. Which pull request is resolved in LinUIAgent and tested on
/// Linux (InboxPullRequestTargetTests); these check the sample rows reach
/// the shared review pane and draw it.
@MainActor
struct PullRequestNotificationViewTests {
    private let rows = Dictionary(uniqueKeysWithValues: SampleWorkspace.items.map { ($0.id, $0) })

    private func sampleStore() throws -> IssueDetailStore {
        let issue = try #require(SampleWorkspace.detail(forIssueID: "issue-arc-482"))
        return IssueDetailStore(fetcher: SampleIssueFetcher(delay: .zero), restored: [issue])
    }

    private func loadedSession(for ref: PullRequestRef) async throws
        -> (PullRequestReviewSession, PullRequestDiff)
    {
        let request = PullRequestWindowRequest(
            ref: ref,
            issueURL: nil,
            issueIdentifier: nil,
            usesSampleData: true
        )
        let session = PullRequestReviewSession(request: request, github: nil)
        await session.model.load()
        let diff = try #require(session.model.diff)
        session.guide.update(diff: diff, settings: AgentSettings(), autoStart: true)
        for _ in 0 ..< 300 where session.guide.isGenerating {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return (session, diff)
    }

    @Test func aReviewRequestRowOpensTheSamplePullRequest() async throws {
        let row = try #require(rows["n-review-1287"])
        #expect(row.opensPullRequest)
        let view = try PullRequestNotificationView(item: row, store: sampleStore(), triage: nil)
        let ref = try #require(view.target.ref)
        #expect(ref == SamplePullRequest.ref)

        let (session, diff) = try await loadedSession(for: ref)
        // The header's CI badge, the Guide and the submit bar's composer.
        #expect(diff.checks?.label == "Checks 14/14")
        #expect(session.guide.phase == .ready)
        #expect(session.guide.outline?.sections.isEmpty == false)
        #expect(session.composer.ref == ref)
    }

    @Test func anIssueReviewRequestOpensTheIssuesPullRequest() throws {
        let row = try #require(rows["n-arc-482-review"])
        #expect(row.opensPullRequest)
        let view = try PullRequestNotificationView(item: row, store: sampleStore(), triage: nil)
        #expect(view.target.ref?.key == SamplePullRequest.ref.key)
    }

    @Test func linearsOpaquePullRequestShowsTheEmptyState() throws {
        let row = try #require(rows["n-review-442"])
        let view = try PullRequestNotificationView(item: row, store: sampleStore(), triage: nil)
        #expect(view.target == .unresolved)
    }

    @Test func anIssueCommentRowKeepsTheIssueLayout() throws {
        let row = try #require(rows["n-arc-477"])
        // IssueDetailView keeps the message card and the issue tabs for it.
        #expect(row.category == .issue)
        #expect(!row.opensPullRequest)
    }

    @Test func signedOutTheReviewOffersGitHubAndLinear() async {
        let request = PullRequestWindowRequest(
            ref: SamplePullRequest.ref,
            issueURL: URL(string: "https://linear.app/northwind/issue/ARC-482"),
            issueIdentifier: "ARC-482",
            usesSampleData: false
        )
        let session = PullRequestReviewSession(request: request, github: nil)
        await session.model.load()
        guard case let .failed(error) = session.model.phase else {
            Issue.record("Expected the load to fail without GitHub, got \(session.model.phase)")
            return
        }
        // With a disconnected GitHubConnection the pane shows the connect prompt.
        #expect(error.needsGitHubConnection)
        let pane = PullRequestDiffPane(
            model: session.model,
            composer: session.composer,
            guide: session.guide,
            suggestion: session.suggestion,
            isSample: false,
            issueURL: request.issueURL,
            issueIdentifier: request.issueIdentifier,
            isEmbedded: true
        )
        #expect(pane.guidedReviewURL?
            .absoluteString == "https://linear.review/northwind/atlas-sync/pull/1287")
        #expect(pane.issueURL != nil)
    }

    @Test func theBannerLinksToWhereTheRowPoints() throws {
        let github = try #require(URL(string: "https://github.com/northwind/atlas-sync/pull/1287"))
        let linear = try #require(URL(string: "https://linear.app/northwind/issue/ARC-482"))
        #expect(NotificationBanner.openLabel(for: github) == "Open on GitHub")
        #expect(NotificationBanner.openLabel(for: linear) == "Open in Linear")
    }

    // MARK: Snapshots

    @Test(arguments: ThemeAppearance.allCases)
    func reviewRequestSnapshot(appearance: ThemeAppearance) async throws {
        let row = try #require(rows["n-review-1287"])
        let (session, _) = try await loadedSession(for: SamplePullRequest.ref)
        let view = VStack(spacing: 0) {
            NotificationBanner(item: row)
            Divider()
            PullRequestDiffPane(
                model: session.model,
                composer: session.composer,
                guide: session.guide,
                suggestion: session.suggestion,
                isSample: true,
                isEmbedded: true
            )
        }
        .frame(width: 1100, height: 820)
        .background(LinUITheme.detail)

        let image = try Snapshot.render(view, appearance: appearance, name: "review-request-\(appearance)")

        let palette = ThemePalette.palette(for: appearance)
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 2, y: 2)), palette.detail))
    }
}
