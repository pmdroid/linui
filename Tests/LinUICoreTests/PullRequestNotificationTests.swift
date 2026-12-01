import Foundation
@testable import LinUICore
import Testing

/// Which inbox rows open the pull request in the detail column, and the
/// one-line quote their banner shows.
struct PullRequestNotificationTests {
    private func item(
        _ type: String,
        category: InboxCategory,
        body: String? = nil,
        notificationCategory: String? = nil
    ) -> InboxItem {
        let actor = Person(id: "maya", displayName: "Maya Chen", avatarURL: nil)
        return InboxItem(
            id: type,
            type: type,
            category: category,
            notificationCategory: notificationCategory,
            createdAt: Date(timeIntervalSince1970: 0),
            actor: actor,
            title: "Sync conflicts drop offline edits",
            message: NotificationMessage(comment: body.map { MessageBody(author: actor, body: $0) })
        )
    }

    @Test(arguments: [
        "pullRequestReviewRequested", "pullRequestComment", "pullRequestApproved",
        "pullRequestChangesRequested", "pullRequestMerged", "pullRequestCommentMention",
    ])
    func everyPullRequestNotificationOpensThePullRequest(type: String) {
        #expect(item(type, category: .pullRequest).opensPullRequest)
    }

    @Test func anIssueReviewRequestOpensThePullRequest() {
        #expect(item("issueReviewRequested", category: .issue).opensPullRequest)
    }

    @Test(arguments: ["issueNewComment", "issueMention", "issueAssignedToYou", "issueStatusChanged"])
    func otherIssueNotificationsKeepTheIssueLayout(type: String) {
        #expect(!item(type, category: .issue).opensPullRequest)
    }

    @Test func theBannerWordingMatchesTheEvent() {
        #expect(item("pullRequestReviewRequested", category: .pullRequest)
            .eventLabel == "requested your review")
        #expect(item("pullRequestComment", category: .pullRequest)
            .eventLabel == "commented on the pull request")
        #expect(item("pullRequestCommentMention", category: .pullRequest).eventLabel == "mentioned you")
    }

    @Test func theBannerQuotesOneShortLine() throws {
        #expect(item("pullRequestReviewRequested", category: .pullRequest).bannerQuote == nil)
        let short = item("pullRequestComment", category: .pullRequest, body: "Could you look at\nthe merge?")
        #expect(short.bannerQuote == "Could you look at the merge?")
        let long = item(
            "pullRequestComment",
            category: .pullRequest,
            body: String(repeating: "word ", count: 80)
        )
        let quote = try #require(long.bannerQuote)
        #expect(quote.count <= InboxItem.bannerQuoteLength)
        #expect(quote.hasSuffix("…"))
    }

    @Test func sampleReviewRowsAreFixtures() throws {
        let byID = Dictionary(uniqueKeysWithValues: SampleWorkspace.items.map { ($0.id, $0) })
        let review = try #require(byID["n-review-1287"])
        #expect(review.opensPullRequest)
        #expect(review.url?.absoluteString == "https://github.com/northwind/atlas-sync/pull/1287")
        let issueReview = try #require(byID["n-arc-482-review"])
        #expect(issueReview.opensPullRequest)
        let opaque = try #require(byID["n-review-442"])
        #expect(opaque.url == nil)
        let comment = try #require(byID["n-arc-477"])
        #expect(!comment.opensPullRequest)
    }
}
