import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// What a pull request notification opens: the pull request, a loading or
/// error state while its issue loads, or the empty state when nothing names
/// a GitHub pull request.
struct InboxPullRequestTargetTests {
    private let byID = Dictionary(uniqueKeysWithValues: SampleWorkspace.items.map { ($0.id, $0) })

    @Test func aGitHubURLOnTheRowOpensThatPullRequest() throws {
        let row = try #require(byID["n-review-1287"])
        let target = InboxPullRequestTarget(item: row, issue: nil)
        #expect(target == .pullRequest(SamplePullRequest.ref))
        #expect(target.ref == SamplePullRequest.ref)
    }

    @Test func anIssueReviewRequestOpensTheIssuesLinkedPullRequest() throws {
        let row = try #require(byID["n-arc-482-review"])
        let issue = try #require(SampleWorkspace.detail(forIssueID: "issue-arc-482"))
        #expect(InboxPullRequestTarget(item: row, issue: issue).ref?.key == SamplePullRequest.ref.key)
    }

    @Test func itWaitsForTheIssueAndReportsItsError() throws {
        let row = try #require(byID["n-arc-482-review"])
        #expect(InboxPullRequestTarget(item: row, issue: nil) == .loading)
        #expect(
            InboxPullRequestTarget(item: row, issue: nil, issueError: "Offline")
                == .failed(message: "Offline")
        )
    }

    @Test func anIssueWithoutAGitHubPullRequestIsUnresolved() throws {
        let row = try #require(byID["n-arc-482-review"])
        var issue = try #require(SampleWorkspace.detail(forIssueID: "issue-arc-482"))
        issue.attachments = []
        #expect(InboxPullRequestTarget(item: row, issue: issue) == .unresolved)
    }

    @Test func linearsOpaquePullRequestIDIsUnresolved() throws {
        let row = try #require(byID["n-review-442"])
        #expect(row.pullRequestID == "pr-442")
        // No URL and no issue: LinUI doesn't guess a GitHub address.
        #expect(InboxPullRequestTarget(item: row, issue: nil) == .unresolved)
    }
}
