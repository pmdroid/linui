import Foundation

/// The address of a GitHub pull request: owner, repository, and number.
///
/// GitHub treats owner and repository names case-insensitively, so two keys
/// are equal when they differ only in case. `owner` and `repo` keep the
/// spelling they were created with for display.
public struct PullRequestKey: Hashable, Sendable, Codable, CustomStringConvertible {
    public let owner: String
    public let repo: String
    public let number: Int

    public init(owner: String, repo: String, number: Int) {
        self.owner = owner
        self.repo = repo
        self.number = number
    }

    /// Reads `https://github.com/{owner}/{repo}/pull/{number}`, with or without
    /// `www.`, a trailing `/files`, `.diff`, `.patch`, a query, or a fragment.
    public init?(url: URL) {
        guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 4, parts[2] == "pull", !parts[0].isEmpty, !parts[1].isEmpty else {
            return nil
        }
        let numberToken = parts[3].split(separator: ".").first.map(String.init) ?? parts[3]
        guard let number = Int(numberToken), number > 0 else {
            return nil
        }
        self.init(owner: parts[0], repo: parts[1], number: number)
    }

    public init?(urlString: String) {
        guard let url = URL(string: urlString) else {
            return nil
        }
        self.init(url: url)
    }

    /// Case-folded `owner/repo#number`. Stable across spellings.
    public var id: String {
        "\(owner.lowercased())/\(repo.lowercased())#\(number)"
    }

    /// `https://github.com/{owner}/{repo}/pull/{number}`. Linear stores GitHub
    /// attachments under this form.
    public var url: URL {
        guard let url = URL(string: "https://github.com/\(owner)/\(repo)/pull/\(number)") else {
            preconditionFailure("Invalid pull request URL for \(owner)/\(repo)#\(number)")
        }
        return url
    }

    /// `https://linear.review/{owner}/{repo}/pull/{number}`, Linear's documented
    /// link that opens a GitHub pull request in Linear Diffs, where the
    /// guided review (the Guide tab) lives. Linear has no public API for
    /// guides (docs/guided-review-spike.md), so LinUI links there instead.
    /// Nil when the owner or repository can't form a path.
    public var linearReviewURL: URL? {
        guard !owner.isEmpty, !repo.isEmpty, number > 0 else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "linear.review"
        components.path = "/\(owner)/\(repo)/pull/\(number)"
        return components.url
    }

    /// `owner/repo #number` for row headers.
    public var description: String {
        "\(owner)/\(repo) #\(number)"
    }

    public static func == (lhs: PullRequestKey, rhs: PullRequestKey) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// Which list of the Reviews bucket a pull request belongs to.
public enum ReviewTab: String, Equatable, Hashable, Sendable, CaseIterable, Identifiable {
    /// Open pull requests that ask for my review (`review-requested:@me`).
    case reviewRequested
    /// Open pull requests I opened (`author:@me`).
    case authored

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .reviewRequested:
            "Review requested"
        case .authored:
            "Authored"
        }
    }
}

/// One open pull request as GitHub's search reports it.
public struct ReviewPullRequest: Equatable, Sendable, Identifiable {
    public var key: PullRequestKey
    public var title: String
    public var author: Person
    public var isDraft: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var commentCount: Int
    public var labels: [IssueLabel]

    public init(
        key: PullRequestKey,
        title: String,
        author: Person,
        isDraft: Bool = false,
        createdAt: Date,
        updatedAt: Date,
        commentCount: Int = 0,
        labels: [IssueLabel] = []
    ) {
        self.key = key
        self.title = title
        self.author = author
        self.isDraft = isDraft
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.commentCount = commentCount
        self.labels = labels
    }

    public var id: String {
        key.id
    }
}

/// A Linear issue that has the pull request attached.
public struct LinkedIssue: Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var identifier: String
    public var title: String
    public var url: URL?
    public var projectID: String?
    public var projectName: String?
    public var projectColor: String?
    public var projectIcon: String?
    public var priority: Int?
    public var priorityLabel: String?

    public init(
        id: String,
        identifier: String,
        title: String,
        url: URL? = nil,
        projectID: String? = nil,
        projectName: String? = nil,
        projectColor: String? = nil,
        projectIcon: String? = nil,
        priority: Int? = nil,
        priorityLabel: String? = nil
    ) {
        self.id = id
        self.identifier = identifier
        self.title = title
        self.url = url
        self.projectID = projectID
        self.projectName = projectName
        self.projectColor = projectColor
        self.projectIcon = projectIcon
        self.priority = priority
        self.priorityLabel = priorityLabel
    }
}

/// A Linear attachment that ties a pull request to an issue.
public struct PullRequestLink: Equatable, Sendable {
    public var key: PullRequestKey
    public var issue: LinkedIssue

    public init(key: PullRequestKey, issue: LinkedIssue) {
        self.key = key
        self.issue = issue
    }
}

/// A row of the Reviews bucket.
public struct ReviewRow: Equatable, Sendable, Identifiable {
    public var pullRequest: ReviewPullRequest
    public var tab: ReviewTab
    /// Linear issues with this pull request attached, ordered by identifier.
    public var linkedIssues: [LinkedIssue]
    public var isUnread: Bool
    /// Unread Linear notifications about this pull request's issues, for
    /// marking them read in Linear when the row is opened.
    public var unreadNotificationIDs: [String]
    /// Whether I was asked personally or only through a team. Always
    /// `.unknown` on the Authored tab.
    public var route: ReviewRequestRoute

    public init(
        pullRequest: ReviewPullRequest,
        tab: ReviewTab,
        linkedIssues: [LinkedIssue] = [],
        isUnread: Bool = true,
        unreadNotificationIDs: [String] = [],
        route: ReviewRequestRoute = .unknown
    ) {
        self.pullRequest = pullRequest
        self.tab = tab
        self.linkedIssues = linkedIssues
        self.isUnread = isUnread
        self.unreadNotificationIDs = unreadNotificationIDs
        self.route = route
    }

    /// Unique across tabs, because one pull request can sit in both.
    public var id: String {
        "\(tab.rawValue):\(pullRequest.id)"
    }

    /// The issue shown on the row. Others are listed in the review pane.
    public var primaryIssue: LinkedIssue? {
        linkedIssues.first
    }
}

/// Both tabs of the Reviews bucket, newest activity first.
public struct ReviewQueue: Equatable, Sendable {
    public var reviewRequested: [ReviewRow]
    public var authored: [ReviewRow]

    public init(reviewRequested: [ReviewRow], authored: [ReviewRow]) {
        self.reviewRequested = reviewRequested
        self.authored = authored
    }

    public static let empty = ReviewQueue(reviewRequested: [], authored: [])

    public func rows(for tab: ReviewTab) -> [ReviewRow] {
        switch tab {
        case .reviewRequested:
            reviewRequested
        case .authored:
            authored
        }
    }

    public func row(id: ReviewRow.ID) -> ReviewRow? {
        reviewRequested.first { $0.id == id } ?? authored.first { $0.id == id }
    }

    /// The sidebar badge: unread pull requests that wait for my review.
    /// Authored pull requests do not count, because nothing waits on me there.
    public var unreadCount: Int {
        reviewRequested.count(where: \.isUnread)
    }

    public var isEmpty: Bool {
        reviewRequested.isEmpty && authored.isEmpty
    }
}
