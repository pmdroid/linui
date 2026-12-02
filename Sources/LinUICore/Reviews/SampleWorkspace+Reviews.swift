import Foundation

/// Fictional Northwind pull requests for the placeholder Reviews bucket.
public extension SampleWorkspace {
    static let reviewRequestedPullRequests: [ReviewPullRequest] = [
        samplePull(
            repo: "atlas-sync",
            number: 1287,
            title: "fix: resolve conflicts with vector clocks",
            author: "maya-chen",
            minutes: 26,
            comments: 4
        ),
        samplePull(
            repo: "billing",
            number: 442,
            title: "fix: keep tax lines on invoice PDFs",
            author: "priya-raman",
            minutes: 90,
            comments: 1
        ),
        samplePull(
            repo: "atlas-sync",
            number: 1290,
            title: "chore: sample sync telemetry at 10%",
            author: "jonas-weber",
            minutes: 300,
            isDraft: true
        ),
    ]

    static let authoredPullRequests: [ReviewPullRequest] = [
        samplePull(
            repo: "mobile",
            number: 88,
            title: "feat: remember the workspace on the welcome screen",
            author: "pascal-m",
            minutes: 120,
            comments: 2
        ),
        samplePull(
            repo: "search",
            number: 51,
            title: "perf: cache recent issues per project",
            author: "pascal-m",
            minutes: 2000
        ),
    ]

    static let reviewLinks: [PullRequestLink] = [
        sampleLink(
            repo: "atlas-sync",
            number: 1287,
            issueID: "issue-arc-482",
            identifier: "ARC-482",
            title: "Sync conflicts drop offline edits",
            projectID: "atlas-sync",
            projectName: "Atlas Sync"
        ),
        sampleLink(
            repo: "billing",
            number: 442,
            issueID: "billing-issue-0",
            identifier: "BIL-100",
            title: "Invoice PDF drops the tax line",
            projectID: "billing-v2",
            projectName: "Billing v2"
        ),
        sampleLink(
            repo: "mobile",
            number: 88,
            issueID: "mobile-issue-0",
            identifier: "MOB-100",
            title: "Welcome screen skips the workspace name",
            projectID: "mobile-onboarding",
            projectName: "Mobile Onboarding"
        ),
    ]

    /// Review requests that name the sample user personally. The telemetry
    /// draft reached them only through a team, so the built-in rule hides it.
    static let directReviewRequestedKeys: Set<PullRequestKey> = [
        PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 1287),
        PullRequestKey(owner: "northwind", repo: "billing", number: 442),
    ]

    /// The sample Reviews bucket, merged with the sample inbox, before the
    /// inbox rules run.
    static func reviewQueue(seen: ReviewSeenMarks = ReviewSeenMarks()) -> ReviewQueue {
        ReviewQueueBuilder.queue(
            reviewRequested: reviewRequestedPullRequests,
            authored: authoredPullRequests,
            links: reviewLinks,
            notifications: items,
            seen: seen,
            directReviewRequested: directReviewRequestedKeys
        )
    }

    private static func samplePull(
        repo: String,
        number: Int,
        title: String,
        author: String,
        minutes: Int,
        isDraft: Bool = false,
        comments: Int = 0
    ) -> ReviewPullRequest {
        ReviewPullRequest(
            key: PullRequestKey(owner: "northwind", repo: repo, number: number),
            title: title,
            author: Person(id: author, displayName: author, avatarURL: nil),
            isDraft: isDraft,
            createdAt: Date().addingTimeInterval(TimeInterval(-(minutes + 600) * 60)),
            updatedAt: Date().addingTimeInterval(TimeInterval(-minutes * 60)),
            commentCount: comments
        )
    }

    private static func sampleLink(
        repo: String,
        number: Int,
        issueID: String,
        identifier: String,
        title: String,
        projectID: String,
        projectName: String
    ) -> PullRequestLink {
        let detail = detail(forIssueID: issueID)
        return PullRequestLink(
            key: PullRequestKey(owner: "northwind", repo: repo, number: number),
            issue: LinkedIssue(
                id: issueID,
                identifier: identifier,
                title: title,
                url: URL(string: "https://linear.app/northwind/issue/\(identifier)"),
                projectID: projectID,
                projectName: projectName,
                priority: detail?.priority,
                priorityLabel: detail?.priorityLabel
            )
        )
    }
}
