import Foundation

/// Builds the Reviews bucket from GitHub's search results, Linear's
/// attachment links, Linear's inbox, and the local seen marks.
///
/// Linear's `PullRequestNotification` only carries an opaque `pullRequestId`
/// that no public query resolves, so it cannot be matched to a GitHub pull
/// request. Read state comes from what can be matched instead:
///
/// - An unread Linear notification about pull-request activity on a linked
///   issue makes the row unread, unless I opened the row in LinUI after the
///   notification arrived.
/// - Otherwise the row is read when the latest of its local seen mark and
///   the `readAt` of those linked notifications is at or after the pull
///   request's `updatedAt`. A new push or comment makes it unread again.
/// - A pull request with no seen mark and no read notification is unread.
public enum ReviewQueueBuilder {
    public static func queue(
        reviewRequested: [ReviewPullRequest],
        authored: [ReviewPullRequest],
        links: [PullRequestLink],
        notifications: [InboxItem],
        seen: ReviewSeenMarks,
        directReviewRequested: Set<PullRequestKey>? = nil
    ) -> ReviewQueue {
        let issuesByKey = issuesByPullRequest(links)
        let activityByIssue = Dictionary(grouping: notifications.filter(\.isPullRequestActivity)) {
            $0.issueID ?? ""
        }
        func rows(_ pulls: [ReviewPullRequest], tab: ReviewTab) -> [ReviewRow] {
            unique(pulls)
                .sorted(by: newestFirst)
                .map { pull in
                    let issues = issuesByKey[pull.key] ?? []
                    let activity = issues.flatMap { activityByIssue[$0.id] ?? [] }
                    var row = row(pull, tab: tab, issues: issues, activity: activity, seen: seen)
                    if tab == .reviewRequested {
                        row.route = ReviewRequestClassifier.route(
                            for: pull.key,
                            direct: directReviewRequested
                        )
                    }
                    return row
                }
        }
        return ReviewQueue(
            reviewRequested: rows(reviewRequested, tab: .reviewRequested),
            authored: rows(authored, tab: .authored)
        )
    }

    /// Linked issues per pull request, without duplicates, ordered by identifier.
    public static func issuesByPullRequest(_ links: [PullRequestLink]) -> [PullRequestKey: [LinkedIssue]] {
        var grouped: [PullRequestKey: [LinkedIssue]] = [:]
        for link in links where grouped[link.key]?.contains(where: { $0.id == link.issue.id }) != true {
            grouped[link.key, default: []].append(link.issue)
        }
        return grouped.mapValues { issues in
            issues.sorted { lhs, rhs in
                lhs.identifier.localizedStandardCompare(rhs.identifier) == .orderedAscending
            }
        }
    }

    private static func row(
        _ pull: ReviewPullRequest,
        tab: ReviewTab,
        issues: [LinkedIssue],
        activity: [InboxItem],
        seen: ReviewSeenMarks
    ) -> ReviewRow {
        let seenAt = seen.seenAt(pull.key)
        let unread = activity.filter(\.isUnread)
        let unseen = unread.filter { notification in
            seenAt.map { notification.createdAt > $0 } ?? true
        }
        let lastRead = ([seenAt] + activity.map(\.readAt)).compactMap(\.self).max()
        let isUnread: Bool = if !unseen.isEmpty {
            true
        } else if let lastRead {
            lastRead < pull.updatedAt
        } else {
            true
        }
        return ReviewRow(
            pullRequest: pull,
            tab: tab,
            linkedIssues: issues,
            isUnread: isUnread,
            unreadNotificationIDs: unread.map(\.id).sorted()
        )
    }

    private static func unique(_ pulls: [ReviewPullRequest]) -> [ReviewPullRequest] {
        var seenKeys = Set<PullRequestKey>()
        return pulls.filter { seenKeys.insert($0.key).inserted }
    }

    private static func newestFirst(_ lhs: ReviewPullRequest, _ rhs: ReviewPullRequest) -> Bool {
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        return lhs.id < rhs.id
    }
}

/// Tells a review request that names me from one that reached me only
/// through a GitHub team (docs/review-requests.md, rule 1).
///
/// `review-requested:@me` includes my teams' requests and
/// `user-review-requested:@me` only mine, so a pull request in the first
/// search and not in the second was asked of a team. When the second search
/// is missing (failed, incomplete or capped) nothing can be told: `.unknown`,
/// and the row stays visible.
public enum ReviewRequestClassifier {
    public static func route(for key: PullRequestKey, direct: Set<PullRequestKey>?) -> ReviewRequestRoute {
        guard let direct else {
            return .unknown
        }
        return direct.contains(key) ? .direct : .teamOnly
    }
}

public extension InboxItem {
    /// True for Linear notifications about pull-request activity, such as a
    /// review request on an issue. Plain issue comments and status changes
    /// do not count, so they do not mark a pull request unread.
    var isPullRequestActivity: Bool {
        if category == .pullRequest {
            return true
        }
        let lowered = type.lowercased()
        return lowered.contains("review") || lowered.contains("pullrequest")
    }
}
