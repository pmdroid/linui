import Foundation
import GitHubAPI
import LinUICore
@testable import LinUIFeatures
import Testing

/// The review session the issue's Review tab and the Reviews pane create
/// inline. macOS only, like the rest of LinUIFeatures.
@MainActor
struct InlineReviewTests {
    @Test func sampleReviewTabLoadsTheSampleDiff() async throws {
        let detail = try #require(SampleWorkspace.detail(forIssueID: "issue-arc-482"))
        let choice = try #require(LinkedReviewChoices(detail.linkedPullRequests).selected(nil))
        let request = try PullRequestWindowRequest(
            ref: #require(choice.ref),
            issueURL: detail.url,
            issueIdentifier: detail.identifier,
            usesSampleData: true
        )

        let session = PullRequestReviewSession(request: request, github: nil)
        #expect(session.model.phase == .loading)
        await session.model.load()

        let diff = try #require(session.model.diff)
        #expect(diff.metadata.number == SamplePullRequest.ref.number)
        #expect(diff.files.count > 50)
        #expect(diff.files.contains { $0.threadCount > 0 })
        #expect(session.composer.ref == request.ref)
    }

    @Test func withoutGitHubTheInlineReviewAsksToConnect() async {
        let request = PullRequestWindowRequest(
            ref: PullRequestRef(key: PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 7)),
            issueURL: nil,
            issueIdentifier: "ARC-1",
            usesSampleData: false
        )
        let session = PullRequestReviewSession(request: request, github: nil)
        await session.model.load()
        guard case let .failed(error) = session.model.phase else {
            Issue.record("Expected the load to fail without GitHub, got \(session.model.phase)")
            return
        }
        #expect(error.needsGitHubConnection)
    }
}
