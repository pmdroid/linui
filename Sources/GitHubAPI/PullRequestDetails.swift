import Foundation

public struct GitHubUser: Equatable, Hashable, Sendable {
    public var login: String
    public var avatarURL: URL?

    public init(login: String, avatarURL: URL? = nil) {
        self.login = login
        self.avatarURL = avatarURL
    }

    /// GitHub returns `user: null` for deleted accounts and shows them as ghost.
    public static let ghost = GitHubUser(login: "ghost")
}

/// `GET /repos/{owner}/{repo}/pulls/{number}`, reduced to what the pane shows.
public struct PullRequestMetadata: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
        case open
        case draft
        case merged
        case closed

        public var label: String {
            rawValue.capitalized
        }
    }

    public var number: Int
    public var title: String
    public var body: String
    public var state: State
    public var author: GitHubUser
    public var headRef: String
    public var baseRef: String
    public var headSHA: String?
    /// The base branch's tip when the pull request was loaded.
    public var baseSHA: String?
    public var url: URL?
    public var additions: Int
    public var deletions: Int
    public var changedFiles: Int
    public var commitCount: Int?

    public init(
        number: Int,
        title: String,
        body: String = "",
        state: State,
        author: GitHubUser,
        headRef: String,
        baseRef: String,
        headSHA: String? = nil,
        baseSHA: String? = nil,
        url: URL? = nil,
        additions: Int = 0,
        deletions: Int = 0,
        changedFiles: Int = 0,
        commitCount: Int? = nil
    ) {
        self.number = number
        self.title = title
        self.body = body
        self.state = state
        self.author = author
        self.headRef = headRef
        self.baseRef = baseRef
        self.headSHA = headSHA
        self.baseSHA = baseSHA
        self.url = url
        self.additions = additions
        self.deletions = deletions
        self.changedFiles = changedFiles
        self.commitCount = commitCount
    }
}

/// One inline comment from `GET /repos/{owner}/{repo}/pulls/{number}/comments`.
public struct ReviewComment: Equatable, Sendable, Identifiable {
    public var id: Int
    public var reviewID: Int?
    /// The first comment of the thread. GitHub points every reply at it.
    public var inReplyToID: Int?
    public var path: String
    /// The line in the current diff. Nil when the comment is outdated: the
    /// code it was written on is no longer part of the diff.
    public var line: Int?
    public var originalLine: Int?
    /// The first line of a multi-line comment.
    public var startLine: Int?
    public var side: DiffSide?
    /// `file` for a comment on the whole file rather than on a line.
    public var subjectType: String?
    public var author: GitHubUser
    public var body: String
    public var createdAt: Date
    public var url: URL?

    public init(
        id: Int,
        reviewID: Int? = nil,
        inReplyToID: Int? = nil,
        path: String,
        line: Int?,
        originalLine: Int? = nil,
        startLine: Int? = nil,
        side: DiffSide?,
        subjectType: String? = "line",
        author: GitHubUser,
        body: String,
        createdAt: Date,
        url: URL? = nil
    ) {
        self.id = id
        self.reviewID = reviewID
        self.inReplyToID = inReplyToID
        self.path = path
        self.line = line
        self.originalLine = originalLine
        self.startLine = startLine
        self.side = side
        self.subjectType = subjectType
        self.author = author
        self.body = body
        self.createdAt = createdAt
        self.url = url
    }

    public var isFileLevel: Bool {
        subjectType == "file"
    }

    /// Where the comment sits in the current diff, if anywhere.
    public var anchor: PatchAnchor? {
        guard !isFileLevel, let line else {
            return nil
        }
        return PatchAnchor(side: side ?? .right, line: line)
    }
}

/// One submitted review from `GET /repos/{owner}/{repo}/pulls/{number}/reviews`.
public struct PullRequestReview: Equatable, Sendable, Identifiable {
    public enum State: String, Equatable, Sendable {
        case approved = "APPROVED"
        case changesRequested = "CHANGES_REQUESTED"
        case commented = "COMMENTED"
        case dismissed = "DISMISSED"
        case pending = "PENDING"

        public var label: String {
            switch self {
            case .approved: "approved"
            case .changesRequested: "requested changes"
            case .commented: "commented"
            case .dismissed: "review dismissed"
            case .pending: "pending review"
            }
        }
    }

    public var id: Int
    public var author: GitHubUser
    public var state: State
    public var body: String
    public var submittedAt: Date?
    public var url: URL?

    public init(
        id: Int,
        author: GitHubUser,
        state: State,
        body: String,
        submittedAt: Date?,
        url: URL? = nil
    ) {
        self.id = id
        self.author = author
        self.state = state
        self.body = body
        self.submittedAt = submittedAt
        self.url = url
    }
}

public enum PullRequestDetailsDecoder {
    public static func metadata(_ data: Data) throws -> PullRequestMetadata {
        let wire: WirePull = try decode(data, what: "pull request")
        let state: PullRequestMetadata.State = if wire.merged == true || wire.mergedAt != nil {
            .merged
        } else if wire.state == "closed" {
            .closed
        } else if wire.draft == true {
            .draft
        } else {
            .open
        }
        return PullRequestMetadata(
            number: wire.number,
            title: wire.title,
            body: wire.body ?? "",
            state: state,
            author: wire.user?.model ?? .ghost,
            headRef: wire.head.ref,
            baseRef: wire.base.ref,
            headSHA: wire.head.sha,
            baseSHA: wire.base.sha,
            url: wire.htmlURL.flatMap(URL.init(string:)),
            additions: wire.additions ?? 0,
            deletions: wire.deletions ?? 0,
            changedFiles: wire.changedFiles ?? 0,
            commitCount: wire.commits
        )
    }

    public static func reviewComments(_ data: Data) throws -> [ReviewComment] {
        let wires: [WireReviewComment] = try decode(data, what: "review comments")
        return wires.map(\.model)
    }

    /// One review comment, as `POST …/comments/{id}/replies` returns it.
    public static func reviewComment(_ data: Data) throws -> ReviewComment {
        let wire: WireReviewComment = try decode(data, what: "review comment")
        return wire.model
    }

    /// Reviews in an unknown state are skipped.
    public static func reviews(_ data: Data) throws -> [PullRequestReview] {
        let wires: [WireReview] = try decode(data, what: "reviews")
        return wires.compactMap(\.model)
    }

    /// One review, as `POST …/reviews` returns it.
    public static func review(_ data: Data) throws -> PullRequestReview {
        let wire: WireReview = try decode(data, what: "review")
        guard let review = wire.model else {
            throw GitHubDecodingError(message: "Unknown review state \(wire.state).")
        }
        return review
    }

    /// GitHub's `{"message": "…"}` error body, if the data is one.
    public static func errorMessage(_ data: Data) -> String? {
        struct Body: Decodable {
            var message: String?
        }
        let message = try? JSONDecoder().decode(Body.self, from: data).message
        return message?.isEmpty == false ? message : nil
    }

    private static func decode<Value: Decodable>(_ data: Data, what: String) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(Value.self, from: data)
        } catch {
            throw GitHubDecodingError(message: "Could not decode the \(what).")
        }
    }
}

private extension WireReviewComment {
    var model: ReviewComment {
        ReviewComment(
            id: id,
            reviewID: pullRequestReviewID,
            inReplyToID: inReplyToID,
            path: path,
            line: line,
            originalLine: originalLine,
            startLine: startLine,
            side: side.flatMap(DiffSide.init(rawValue:)),
            subjectType: subjectType,
            author: user?.model ?? .ghost,
            body: body,
            createdAt: createdAt,
            url: htmlURL.flatMap(URL.init(string:))
        )
    }
}

private extension WireReview {
    var model: PullRequestReview? {
        guard let state = PullRequestReview.State(rawValue: state) else {
            return nil
        }
        return PullRequestReview(
            id: id,
            author: user?.model ?? .ghost,
            state: state,
            body: body ?? "",
            submittedAt: submittedAt,
            url: htmlURL.flatMap(URL.init(string:))
        )
    }
}

private struct WireUser: Decodable {
    var login: String
    var avatarURL: String?

    enum CodingKeys: String, CodingKey {
        case login
        case avatarURL = "avatar_url"
    }

    var model: GitHubUser {
        GitHubUser(login: login, avatarURL: avatarURL.flatMap(URL.init(string:)))
    }
}

private struct WireBranch: Decodable {
    var ref: String
    var sha: String?
}

private struct WirePull: Decodable {
    var number: Int
    var title: String
    var body: String?
    var state: String
    var draft: Bool?
    var merged: Bool?
    var mergedAt: String?
    var user: WireUser?
    var head: WireBranch
    var base: WireBranch
    var htmlURL: String?
    var additions: Int?
    var deletions: Int?
    var changedFiles: Int?
    var commits: Int?

    enum CodingKeys: String, CodingKey {
        case number, title, body, state, draft, merged, user, head, base, additions, deletions, commits
        case mergedAt = "merged_at"
        case htmlURL = "html_url"
        case changedFiles = "changed_files"
    }
}

private struct WireReviewComment: Decodable {
    var id: Int
    var pullRequestReviewID: Int?
    var inReplyToID: Int?
    var path: String
    var line: Int?
    var originalLine: Int?
    var startLine: Int?
    var side: String?
    var subjectType: String?
    var user: WireUser?
    var body: String
    var createdAt: Date
    var htmlURL: String?

    enum CodingKeys: String, CodingKey {
        case id, path, line, side, user, body
        case pullRequestReviewID = "pull_request_review_id"
        case inReplyToID = "in_reply_to_id"
        case originalLine = "original_line"
        case startLine = "start_line"
        case subjectType = "subject_type"
        case createdAt = "created_at"
        case htmlURL = "html_url"
    }
}

private struct WireReview: Decodable {
    var id: Int
    var user: WireUser?
    var state: String
    var body: String?
    var submittedAt: Date?
    var htmlURL: String?

    enum CodingKeys: String, CodingKey {
        case id, user, state, body
        case submittedAt = "submitted_at"
        case htmlURL = "html_url"
    }
}
