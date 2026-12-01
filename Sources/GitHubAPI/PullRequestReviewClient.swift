import Foundation
import LinearAPI
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// One review as it goes to `POST /repos/{o}/{r}/pulls/{n}/reviews`.
public struct ReviewSubmission: Equatable, Sendable {
    public var event: ReviewEvent
    public var body: String
    /// The head commit the diff was loaded at. GitHub places the comments'
    /// lines in that commit's diff.
    public var commitID: String?
    public var comments: [DraftReviewComment]

    public init(event: ReviewEvent, body: String, commitID: String?, comments: [DraftReviewComment]) {
        self.event = event
        self.body = body
        self.commitID = commitID
        self.comments = comments
    }

    /// The JSON body. An empty summary and an empty comment list are left
    /// out rather than sent empty.
    public func jsonBody() throws -> Data {
        let wire = WireSubmission(
            commitID: commitID,
            body: body.isEmpty ? nil : body,
            event: event.rawValue,
            comments: comments.isEmpty ? nil : comments.map {
                WireDraftComment(path: $0.path, line: $0.line, side: $0.side.rawValue, body: $0.body)
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(wire)
    }
}

/// Sends reviews and thread replies to GitHub. The live client is
/// `PullRequestReviewClient`; the sample workspace uses `SampleReviewSubmitter`.
public protocol PullRequestReviewSubmitting: Sendable {
    /// The pull request's current head commit.
    func headSHA(of ref: PullRequestRef) async throws(ReviewSubmitError) -> String?
    func submitReview(
        _ submission: ReviewSubmission,
        on ref: PullRequestRef
    ) async throws(ReviewSubmitError) -> PullRequestReview
    /// Posts `body` as a reply to the thread that starts with `threadID`.
    func reply(
        _ body: String,
        toThread threadID: Int,
        on ref: PullRequestRef
    ) async throws(ReviewSubmitError) -> ReviewComment
}

/// Submits reviews over GitHub's REST API.
///
/// - `POST /repos/{o}/{r}/pulls/{n}/reviews` with `event`, `body`,
///   `commit_id` and `comments[{ path, line, side, body }]` creates and
///   submits a review in one request.
/// - `POST /repos/{o}/{r}/pulls/{n}/comments/{id}/replies` answers an
///   existing thread. The reviews endpoint has no way to reply to a thread.
///
/// Writing needs the GitHub App's Pull requests: Read and write permission.
/// Linear's GitHub integration picks up the submitted review, so it shows
/// in Linear too. The transport adds the token, like `PullRequestDiffClient`.
public struct PullRequestReviewClient: PullRequestReviewSubmitting {
    private let transport: any HTTPTransport
    private let base: URL
    private let now: @Sendable () -> Date

    public init(
        transport: any HTTPTransport,
        base: URL = GitHubEndpoint.apiBase,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.base = base
        self.now = now
    }

    public func headSHA(of ref: PullRequestRef) async throws(ReviewSubmitError) -> String? {
        let data = try await send(method: "GET", path: ref.pullsPath, body: nil)
        do {
            return try PullRequestDetailsDecoder.metadata(data).headSHA
        } catch {
            throw .decoding("GitHub's pull request response was not readable.")
        }
    }

    public func submitReview(
        _ submission: ReviewSubmission,
        on ref: PullRequestRef
    ) async throws(ReviewSubmitError) -> PullRequestReview {
        let body: Data
        do {
            body = try submission.jsonBody()
        } catch {
            throw .decoding("LinUI couldn't encode the review.")
        }
        let data = try await send(method: "POST", path: "\(ref.pullsPath)/reviews", body: body)
        do {
            return try PullRequestDetailsDecoder.review(data)
        } catch {
            // GitHub took the review; only its reply was unreadable.
            return PullRequestReview(
                id: 0,
                author: .ghost,
                state: submission.event.submittedState,
                body: submission.body,
                submittedAt: now()
            )
        }
    }

    public func reply(
        _ body: String,
        toThread threadID: Int,
        on ref: PullRequestRef
    ) async throws(ReviewSubmitError) -> ReviewComment {
        let payload: Data
        do {
            payload = try JSONEncoder().encode(["body": body])
        } catch {
            throw .decoding("LinUI couldn't encode the reply.")
        }
        let data = try await send(
            method: "POST",
            path: "\(ref.pullsPath)/comments/\(threadID)/replies",
            body: payload
        )
        do {
            return try PullRequestDetailsDecoder.reviewComment(data)
        } catch {
            throw .decoding("GitHub posted the reply, but its response was not readable.")
        }
    }

    private func send(method: String, path: String, body: Data?) async throws(ReviewSubmitError) -> Data {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        request.setValue(GitHubEndpoint.jsonAccept, forHTTPHeaderField: "Accept")
        request.setValue(GitHubAuthEndpoint.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw ReviewSubmitError(transportError: error)
        }
        if let failure = ReviewSubmitError(
            status: response.statusCode,
            headers: { response.value(forHTTPHeaderField: $0) },
            body: data,
            now: now()
        ) {
            throw failure
        }
        return data
    }

    private func url(_ path: String) -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + path
        return components.url ?? base
    }
}

extension ReviewEvent {
    var submittedState: PullRequestReview.State {
        switch self {
        case .comment: .commented
        case .requestChanges: .changesRequested
        case .approve: .approved
        }
    }
}

/// Pretends to submit, for the sample workspace. Nothing leaves the Mac.
public struct SampleReviewSubmitter: PullRequestReviewSubmitting {
    public init() {}

    public func headSHA(of _: PullRequestRef) async throws(ReviewSubmitError) -> String? {
        await pause()
        return SamplePullRequest.snapshot().metadata.headSHA
    }

    public func submitReview(
        _ submission: ReviewSubmission,
        on _: PullRequestRef
    ) async throws(ReviewSubmitError) -> PullRequestReview {
        await pause()
        return PullRequestReview(
            id: Int.random(in: 10000 ... 99999),
            author: GitHubUser(login: "you"),
            state: submission.event.submittedState,
            body: submission.body,
            submittedAt: Date()
        )
    }

    public func reply(
        _ body: String,
        toThread threadID: Int,
        on _: PullRequestRef
    ) async throws(ReviewSubmitError) -> ReviewComment {
        await pause()
        return ReviewComment(
            id: Int.random(in: 10000 ... 99999),
            inReplyToID: threadID,
            path: "",
            line: nil,
            side: nil,
            author: GitHubUser(login: "you"),
            body: body,
            createdAt: Date()
        )
    }

    private func pause() async {
        try? await Task.sleep(for: .milliseconds(300))
    }
}

private struct WireSubmission: Encodable {
    var commitID: String?
    var body: String?
    var event: String
    var comments: [WireDraftComment]?

    enum CodingKeys: String, CodingKey {
        case body, event, comments
        case commitID = "commit_id"
    }
}

private struct WireDraftComment: Encodable {
    var path: String
    var line: Int
    var side: String
    var body: String
}
