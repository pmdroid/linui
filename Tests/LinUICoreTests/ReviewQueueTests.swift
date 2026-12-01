import Foundation
@testable import LinUICore
import Testing

struct PullRequestKeyTests {
    @Test func parsesPullRequestURLsAndComparesWithoutCase() throws {
        let key =
            try #require(PullRequestKey(urlString: "https://github.com/Northwind/Atlas-Sync/pull/1287/files"))
        #expect(key.owner == "Northwind")
        #expect(key.number == 1287)
        #expect(key.id == "northwind/atlas-sync#1287")
        #expect(key.description == "Northwind/Atlas-Sync #1287")
        #expect(key.url.absoluteString == "https://github.com/Northwind/Atlas-Sync/pull/1287")
        #expect(key == PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 1287))
        #expect(Set([key, PullRequestKey(owner: "NORTHWIND", repo: "atlas-sync", number: 1287)]).count == 1)
        #expect(PullRequestKey(urlString: "https://github.com/northwind/atlas-sync/issues/12") == nil)
        #expect(PullRequestKey(urlString: "https://example.com/northwind/atlas-sync/pull/12") == nil)
        #expect(PullRequestKey(urlString: "https://github.com/northwind/atlas-sync/pull/0") == nil)
    }

    @Test func linksToTheGuidedReviewInLinear() throws {
        let key = try #require(PullRequestKey(urlString: "https://github.com/Acme/web.app_2/pull/12/files"))
        let url = try #require(key.linearReviewURL)
        #expect(url.absoluteString == "https://linear.review/Acme/web.app_2/pull/12")
    }

    @Test func hasNoGuidedReviewLinkWithoutAnOwnerRepoOrNumber() {
        #expect(PullRequestKey(owner: "", repo: "atlas", number: 1).linearReviewURL == nil)
        #expect(PullRequestKey(owner: "northwind", repo: "", number: 1).linearReviewURL == nil)
        #expect(PullRequestKey(owner: "northwind", repo: "atlas", number: 0).linearReviewURL == nil)
    }

    @Test func percentEncodesPathCharactersInTheGuidedReviewLink() throws {
        let url = try #require(PullRequestKey(owner: "north wind", repo: "atlas", number: 3).linearReviewURL)
        #expect(url.absoluteString == "https://linear.review/north%20wind/atlas/pull/3")
        #expect(url.host == "linear.review")
    }
}

struct ReviewQueueBuilderTests {
    @Test func linksIssuesSortsNewestFirstAndKeepsTabsApart() throws {
        let queue = ReviewQueueBuilder.queue(
            reviewRequested: [
                reviewPull(1, updated: 10),
                reviewPull(2, updated: 30),
                reviewPull(1, updated: 10),
            ],
            authored: [reviewPull(9, updated: 5)],
            links: [
                reviewLink(1, issue: "ARC-10"),
                reviewLink(1, issue: "ARC-9"),
                reviewLink(1, issue: "ARC-9"),
                PullRequestLink(
                    key: PullRequestKey(owner: "NORTHWIND", repo: "Atlas", number: 9),
                    issue: linkedIssue("ARC-1")
                ),
            ],
            notifications: [],
            seen: ReviewSeenMarks()
        )
        #expect(queue.reviewRequested.map(\.pullRequest.key.number) == [2, 1])
        let first = try #require(queue.reviewRequested.last)
        #expect(first.linkedIssues.map(\.identifier) == ["ARC-9", "ARC-10"])
        #expect(first.primaryIssue?.projectName == "Atlas Sync")
        #expect(queue.reviewRequested.first?.linkedIssues.isEmpty == true)
        #expect(queue.authored.map(\.tab) == [.authored])
        #expect(queue.authored.first?.primaryIssue?.identifier == "ARC-1")
        #expect(queue.row(id: "authored:northwind/atlas#9")?.pullRequest.key.number == 9)
        #expect(queue.rows(for: .reviewRequested).count == 2)
    }

    @Test func unopenedPullRequestsAreUnreadAndOnlyReviewRequestsCount() {
        let queue = ReviewQueueBuilder.queue(
            reviewRequested: [reviewPull(1, updated: 10)],
            authored: [reviewPull(2, updated: 10), reviewPull(3, updated: 10)],
            links: [],
            notifications: [],
            seen: ReviewSeenMarks()
        )
        #expect(queue.reviewRequested.allSatisfy { $0.isUnread })
        #expect(queue.authored.allSatisfy { $0.isUnread })
        #expect(queue.unreadCount == 1)
    }

    @Test func aSeenMarkReadsUntilThePullRequestChangesAgain() {
        var seen = ReviewSeenMarks()
        seen.markSeen(reviewPull(1, updated: 10), at: reviewDate(20))
        let quiet = ReviewQueueBuilder.queue(
            reviewRequested: [reviewPull(1, updated: 15)],
            authored: [],
            links: [],
            notifications: [],
            seen: seen
        )
        #expect(quiet.reviewRequested.first?.isUnread == false)

        let pushed = ReviewQueueBuilder.queue(
            reviewRequested: [reviewPull(1, updated: 25)],
            authored: [],
            links: [],
            notifications: [],
            seen: seen
        )
        #expect(pushed.reviewRequested.first?.isUnread == true)
    }

    @Test func linearReviewNotificationsOnLinkedIssuesDriveReadState() throws {
        let unread = ReviewQueueBuilder.queue(
            reviewRequested: [reviewPull(1, updated: 10)],
            authored: [],
            links: [reviewLink(1, issue: "ARC-1")],
            notifications: [
                reviewNotification(
                    "n-review",
                    type: "issueReviewRequested",
                    issueID: "id-ARC-1",
                    readAt: nil
                ),
                reviewNotification(
                    "n-old",
                    type: "issueReviewRequested",
                    issueID: "id-ARC-1",
                    readAt: reviewDate(1)
                ),
            ],
            seen: ReviewSeenMarks()
        )
        let row = try #require(unread.reviewRequested.first)
        #expect(row.isUnread)
        #expect(row.unreadNotificationIDs == ["n-review"])

        var opened = ReviewSeenMarks()
        opened.markSeen(reviewPull(1, updated: 10), at: reviewDate(3))
        let openedBefore = ReviewQueueBuilder.queue(
            reviewRequested: [reviewPull(1, updated: 10)],
            authored: [],
            links: [reviewLink(1, issue: "ARC-1")],
            notifications: [
                reviewNotification(
                    "n-late",
                    type: "issueReviewRequested",
                    issueID: "id-ARC-1",
                    readAt: nil,
                    createdAt: reviewDate(15)
                ),
            ],
            seen: opened
        )
        #expect(openedBefore.reviewRequested.first?.isUnread == true)

        let readInLinear = ReviewQueueBuilder.queue(
            reviewRequested: [reviewPull(1, updated: 10)],
            authored: [],
            links: [reviewLink(1, issue: "ARC-1")],
            notifications: [
                reviewNotification(
                    "n-review",
                    type: "issueReviewRequested",
                    issueID: "id-ARC-1",
                    readAt: reviewDate(12)
                ),
            ],
            seen: ReviewSeenMarks()
        )
        #expect(readInLinear.reviewRequested.first?.isUnread == false)
    }

    @Test func plainIssueActivityDoesNotTouchReviewRows() throws {
        var seen = ReviewSeenMarks()
        seen.markSeen(reviewPull(1, updated: 10), at: reviewDate(10))
        let queue = ReviewQueueBuilder.queue(
            reviewRequested: [reviewPull(1, updated: 10)],
            authored: [],
            links: [reviewLink(1, issue: "ARC-1")],
            notifications: [
                reviewNotification("n-comment", type: "issueComment", issueID: "id-ARC-1", readAt: nil),
                reviewNotification(
                    "n-elsewhere",
                    type: "issueReviewRequested",
                    issueID: "id-ARC-2",
                    readAt: nil
                ),
            ],
            seen: seen
        )
        let row = try #require(queue.reviewRequested.first)
        #expect(!row.isUnread)
        #expect(row.unreadNotificationIDs.isEmpty)
        #expect(reviewNotification("p", type: "x", issueID: nil, readAt: nil, category: .pullRequest)
            .isPullRequestActivity)
    }
}

struct ReviewSampleQueueTests {
    @Test func sampleReviewsLinkIssuesAndReadOnOpen() throws {
        var seen = ReviewSeenMarks()
        let queue = SampleWorkspace.reviewQueue(seen: seen)
        #expect(queue.reviewRequested.map(\.pullRequest.key.number) == [1287, 442, 1290])
        #expect(queue.reviewRequested.map { $0.primaryIssue?.identifier } == ["ARC-482", "BIL-100", nil])
        #expect(queue.authored.map(\.pullRequest.key.number) == [88, 51])
        #expect(queue.authored.first?.primaryIssue?.projectName == "Mobile Onboarding")
        #expect(queue.unreadCount == 3)

        let review = try #require(queue.reviewRequested.first)
        #expect(review.unreadNotificationIDs == ["n-arc-482-review"])

        seen.markSeen(review.pullRequest, at: Date())
        let opened = SampleWorkspace.reviewQueue(seen: seen)
        #expect(opened.reviewRequested.first?.isUnread == false)
        #expect(opened.unreadCount == 2)
    }
}

struct ReviewSeenMarksTests {
    @Test func markNeverPrecedesTheUpdateAndPruneDropsClosedPullRequests() {
        var marks = ReviewSeenMarks()
        marks.markSeen(reviewPull(1, updated: 50), at: reviewDate(40))
        marks.markSeen(reviewPull(2, updated: 5), at: reviewDate(40))
        #expect(marks.seenAt(reviewKey(1)) == reviewDate(50))
        #expect(marks.seenAt(reviewKey(2)) == reviewDate(40))

        marks.markSeen(reviewPull(1, updated: 50), at: reviewDate(45))
        #expect(marks.seenAt(reviewKey(1)) == reviewDate(50))

        marks.prune(keeping: [reviewKey(2)])
        #expect(marks.seenAt(reviewKey(1)) == nil)
        #expect(marks.seenAt(reviewKey(2)) == reviewDate(40))
    }

    @Test func userDefaultsStoreRoundTrips() throws {
        let suite = "linui.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsReviewSeenStore(defaults: defaults)
        #expect(store.load() == ReviewSeenMarks())

        var marks = ReviewSeenMarks()
        marks.markSeen(reviewPull(1, updated: 10), at: reviewDate(20))
        store.save(marks)
        #expect(store.load() == marks)
    }
}

func reviewPull(_ number: Int, updated minutes: Int, repo: String = "atlas") -> ReviewPullRequest {
    ReviewPullRequest(
        key: reviewKey(number, repo: repo),
        title: "PR \(number)",
        author: Person(id: "maya", displayName: "maya", avatarURL: nil),
        createdAt: reviewDate(0),
        updatedAt: reviewDate(minutes)
    )
}

func reviewKey(_ number: Int, repo: String = "atlas") -> PullRequestKey {
    PullRequestKey(owner: "northwind", repo: repo, number: number)
}

func reviewDate(_ minutes: Int) -> Date {
    Date(timeIntervalSince1970: 1_800_000_000 + TimeInterval(minutes * 60))
}

private func linkedIssue(_ identifier: String) -> LinkedIssue {
    LinkedIssue(
        id: "id-\(identifier)",
        identifier: identifier,
        title: "Issue \(identifier)",
        projectID: "p-atlas",
        projectName: "Atlas Sync"
    )
}

private func reviewLink(_ number: Int, issue identifier: String) -> PullRequestLink {
    PullRequestLink(key: reviewKey(number), issue: linkedIssue(identifier))
}

private func reviewNotification(
    _ id: String,
    type: String,
    issueID: String?,
    readAt: Date?,
    category: InboxCategory = .issue,
    createdAt: Date = reviewDate(0)
) -> InboxItem {
    InboxItem(
        id: id,
        type: type,
        category: category,
        readAt: readAt,
        createdAt: createdAt,
        actor: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil),
        title: "Title",
        issueID: issueID
    )
}
