import Foundation
@testable import GitHubAPI
import LinearAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Answers GitHub requests by method and path, and records what was sent.
private actor ScriptedGitHub: HTTPTransport {
    struct Reply {
        var status: Int
        var body: String
        var headers: [String: String] = [:]
    }

    private var routes: [String: Reply] = [:]
    private(set) var requests: [URLRequest] = []
    var failWith: (any Error)?

    func route(_ method: String, _ path: String, _ reply: Reply) {
        routes["\(method) \(path)"] = reply
    }

    func fail(with error: any Error) {
        failWith = error
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if let failWith {
            throw failWith
        }
        guard let url = request.url else {
            throw URLError(.badURL)
        }
        let reply = routes["\(request.httpMethod ?? "GET") \(url.path)"]
            ?? Reply(status: 404, body: #"{"message":"Not Found"}"#)
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: reply.status,
            httpVersion: "HTTP/1.1",
            headerFields: reply.headers
        ) else {
            throw URLError(.badServerResponse)
        }
        return (Data(reply.body.utf8), response)
    }

    /// "METHOD /path" for each request, in order.
    var calls: [String] {
        requests.map { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" }
    }

    func bodyData(_ index: Int) -> Data? {
        index < requests.count ? requests[index].httpBody : nil
    }
}

/// The JSON object a request sent.
private func jsonBody(_ data: Data?) throws -> [String: Any] {
    let data = try #require(data)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private let pulls = "/repos/northwind/atlas-sync/pulls/1287"
private let pullJSON = """
{"number":1287,"title":"t","state":"open","head":{"ref":"h","sha":"head1"},"base":{"ref":"b"}}
"""
private let reviewJSON = """
{"id":77,"user":{"login":"me"},"state":"APPROVED","body":"",\
"submitted_at":"2026-12-01T10:00:00Z"}
"""
private let replyJSON = """
{"id":601,"in_reply_to_id":501,"path":"a.swift","line":42,"side":"RIGHT","user":{"login":"me"},\
"body":"agreed","created_at":"2026-12-01T10:00:00Z"}
"""

private func client(_ github: ScriptedGitHub) -> PullRequestReviewClient {
    PullRequestReviewClient(transport: github, now: { Date(timeIntervalSince1970: 1000) })
}

struct PullRequestReviewClientTests {
    @Test func postsTheReviewWithEventCommitAndLineComments() async throws {
        let github = ScriptedGitHub()
        await github.route("POST", "\(pulls)/reviews", .init(status: 200, body: reviewJSON))
        let submission = ReviewSubmission(
            event: .requestChanges,
            body: "Needs a test",
            commitID: "head1",
            comments: [
                DraftReviewComment(
                    path: "a.swift",
                    anchor: PatchAnchor(side: .left, line: 41),
                    body: "gone?"
                ),
                DraftReviewComment(path: "a.swift", anchor: PatchAnchor(side: .right, line: 44), body: "nit"),
            ]
        )
        let review = try await client(github).submitReview(submission, on: SamplePullRequest.ref)
        #expect(review.id == 77)
        let request = try #require(await github.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try await jsonBody(github.bodyData(0))
        #expect(body["event"] as? String == "REQUEST_CHANGES")
        #expect(body["commit_id"] as? String == "head1")
        #expect(body["body"] as? String == "Needs a test")
        let comments = try #require(body["comments"] as? [[String: Any]])
        #expect(comments.count == 2)
        #expect(comments[0]["path"] as? String == "a.swift")
        #expect(comments[0]["line"] as? Int == 41)
        #expect(comments[0]["side"] as? String == "LEFT")
        #expect(comments[1]["side"] as? String == "RIGHT")
        #expect(comments[1]["body"] as? String == "nit")
        #expect(comments[0]["position"] == nil)
    }

    @Test func anApprovalWithoutTextSendsNoBodyOrComments() throws {
        let data = try ReviewSubmission(event: .approve, body: "", commitID: nil, comments: []).jsonBody()
        #expect(String(bytes: data, encoding: .utf8) == #"{"event":"APPROVE"}"#)
    }

    @Test func repliesGoToTheThreadsRepliesEndpoint() async throws {
        let github = ScriptedGitHub()
        await github.route("POST", "\(pulls)/comments/501/replies", .init(status: 201, body: replyJSON))
        let reply = try await client(github).reply("agreed", toThread: 501, on: SamplePullRequest.ref)
        #expect(reply.inReplyToID == 501)
        #expect(try await jsonBody(github.bodyData(0))["body"] as? String == "agreed")
    }

    @Test func readsTheHeadCommit() async throws {
        let github = ScriptedGitHub()
        await github.route("GET", pulls, .init(status: 200, body: pullJSON))
        #expect(try await client(github).headSHA(of: SamplePullRequest.ref) == "head1")
    }

    private func failure(_ reply: ScriptedGitHub.Reply) async -> ReviewSubmitError? {
        let github = ScriptedGitHub()
        await github.route("POST", "\(pulls)/reviews", reply)
        let submission = ReviewSubmission(event: .approve, body: "", commitID: "head1", comments: [])
        do {
            _ = try await client(github).submitReview(submission, on: SamplePullRequest.ref)
            return nil
        } catch {
            return error
        }
    }

    @Test func explainsMissingWritePermission() async {
        let error = await failure(.init(
            status: 403,
            body: #"{"message":"Resource not accessible by integration"}"#,
            headers: ["X-Accepted-GitHub-Permissions": "pull_requests=write"]
        ))
        #expect(error == .noPermission(
            message: "Resource not accessible by integration",
            permissions: "pull_requests=write"
        ))
        #expect(error?.message.contains("Read and write") == true)
        #expect(error?.message.contains("pull_requests=write") == true)
    }

    @Test func aLineOutsideTheDiffIsAStaleCommit() async {
        let error = await failure(.init(
            status: 422,
            body: #"{"errors":["Pull request review thread line must be part of the diff"]}"#
        ))
        #expect(error == .staleCommit(detail: "Pull request review thread line must be part of the diff"))
        #expect(error?.message.contains("Reload") == true)
    }

    @Test func approvingYourOwnPullRequestIsRejectedWithAHint() async {
        let error = await failure(.init(
            status: 422,
            body: #"{"message":"Unprocessable Entity","errors":["Can not approve your own pull request"]}"#
        ))
        #expect(error == .rejected("Can not approve your own pull request"))
        #expect(error?.message.contains("as a comment") == true)
    }

    @Test func readsObjectStyleValidationErrors() {
        let body = Data(#"{"errors":[{"resource":"PullRequestReview","code":"invalid","field":"event"}]}"#
            .utf8)
        #expect(GitHubValidationErrors.detail(body) == "event invalid")
    }

    @Test func classifiesSignInSSOAndRateLimits() async {
        #expect(await failure(.init(status: 401, body: "{}")) == .unauthorized)
        let sso = await failure(.init(
            status: 403,
            body: "{}",
            headers: ["X-GitHub-SSO": "required; url=https://github.com/orgs/acme/sso"]
        ))
        #expect(sso == .ssoRequired(URL(string: "https://github.com/orgs/acme/sso")))
        let limited = await failure(.init(status: 429, body: "{}", headers: ["Retry-After": "60"]))
        #expect(limited == .rateLimited(resetAt: Date(timeIntervalSince1970: 1060)))
        #expect(await failure(.init(status: 500, body: #"{"message":"boom"}"#)) == .http(
            status: 500,
            message: "boom"
        ))
    }

    @Test func noGitHubAccountIsNotConnected() async {
        let github = ScriptedGitHub()
        await github.fail(with: GitHubTokenStoreError.notConnected)
        await #expect(throws: ReviewSubmitError.notConnected) {
            try await client(github).headSHA(of: SamplePullRequest.ref)
        }
    }
}

@MainActor
struct PullRequestReviewComposerTests {
    private let defaults = UserDefaults(suiteName: "linui.tests.composer.\(UUID().uuidString)") ?? .standard
    private let thread = ReviewThread(comments: [ReviewComment(
        id: 501,
        path: "Sources/A.swift",
        line: 42,
        side: .right,
        author: .ghost,
        body: "why?",
        createdAt: Date()
    )])

    private func composer(_ github: ScriptedGitHub) -> PullRequestReviewComposer {
        PullRequestReviewComposer(
            ref: SamplePullRequest.ref,
            store: ReviewDraftStore(defaults: defaults),
            submitter: client(github)
        )
    }

    private var diff: PullRequestDiff {
        reviewTestDiff(patch: reviewTestPatch, comments: thread.comments)
    }

    /// Adds a comment on new42 (clicked in the unified view), one on old41
    /// (clicked in the left half of the split view), a reply, and a summary.
    private func fill(_ composer: PullRequestReviewComposer) throws {
        let lines = try #require(diff.files.first?.content.hunks.first?.lines)
        let new42 = try #require(lines.first { $0.text == "new42" })
        let old41 = try #require(lines.first { $0.text == "old41" })
        composer.startComment(on: new42, in: .unified, path: "Sources/A.swift")
        #expect(composer.editingAnchor(in: "Sources/A.swift") == PatchAnchor(side: .right, line: 42))
        composer.addComment("  nit  ", path: "Sources/A.swift", anchor: PatchAnchor(side: .right, line: 42))
        composer.startComment(on: old41, in: .left, path: "Sources/A.swift")
        if case let .line(path, anchor) = composer.editing {
            composer.addComment("gone?", path: path, anchor: anchor)
        }
        composer.addReply("agreed", to: thread)
        composer.summary = "Two things"
    }

    @Test func draftsSurviveARestartUntilSubmitted() throws {
        let github = ScriptedGitHub()
        let first = composer(github)
        try fill(first)
        #expect(first.editing == nil)
        #expect(first.draft.comments.map(\.body) == ["nit", "gone?"])
        let reopened = composer(github)
        #expect(reopened.draft == first.draft)
        #expect(reopened.comments(in: "Sources/A.swift").count == 2)
        #expect(reopened.replies(to: 501).map(\.body) == ["agreed"])
        reopened.discardAll()
        #expect(composer(github).draft.isEmpty)
    }

    @Test func blankCommentsAreNotKeptAndEditingCanDiscard() throws {
        let composer = composer(ScriptedGitHub())
        #expect(composer.addComment("  ", path: "a", anchor: PatchAnchor(side: .right, line: 1)) == nil)
        let comment = try #require(composer.addComment(
            "x",
            path: "a",
            anchor: PatchAnchor(side: .right, line: 1)
        ))
        composer.updateComment(comment.id, body: "y")
        #expect(composer.draft.comments.map(\.body) == ["y"])
        composer.updateComment(comment.id, body: "")
        #expect(composer.draft.comments.isEmpty)
    }

    @Test func submitsRepliesThenTheReviewAndClearsTheDrafts() async throws {
        let github = ScriptedGitHub()
        await github.route("GET", pulls, .init(status: 200, body: pullJSON))
        await github.route("POST", "\(pulls)/comments/501/replies", .init(status: 201, body: replyJSON))
        await github.route("POST", "\(pulls)/reviews", .init(status: 200, body: reviewJSON))
        let composer = composer(github)
        try fill(composer)
        #expect(await composer.submit(.approve, against: diff))
        #expect(composer.phase == .submitted(.approve))
        #expect(await github.calls == [
            "GET \(pulls)",
            "POST \(pulls)/comments/501/replies",
            "POST \(pulls)/reviews",
        ])
        let body = try await jsonBody(github.bodyData(2))
        #expect(body["commit_id"] as? String == "head1")
        #expect(body["body"] as? String == "Two things")
        let comments = try #require(body["comments"] as? [[String: Any]])
        #expect(comments.map { "\($0["side"] ?? "")\($0["line"] ?? "")" } == ["RIGHT42", "LEFT41"])
        #expect(composer.draft.isEmpty)
        #expect(self.composer(github).draft.isEmpty)
    }

    @Test func newCommitsStopTheSubmitAndKeepTheDrafts() async throws {
        let github = ScriptedGitHub()
        await github.route("GET", pulls, .init(status: 200, body: pullJSON.replacingOccurrences(
            of: "head1",
            with: "head2"
        )))
        let composer = composer(github)
        try fill(composer)
        let before = composer.draft
        #expect(await !composer.submit(.comment, against: diff))
        #expect(composer.phase == .failed(.staleCommit(detail: nil)))
        #expect(await github.calls == ["GET \(pulls)"])
        #expect(self.composer(github).draft == before)
    }

    @Test func aRefusedReviewKeepsItsCommentsButNotTheRepliesAlreadyPosted() async throws {
        let github = ScriptedGitHub()
        await github.route("GET", pulls, .init(status: 200, body: pullJSON))
        await github.route("POST", "\(pulls)/comments/501/replies", .init(status: 201, body: replyJSON))
        await github.route("POST", "\(pulls)/reviews", .init(
            status: 403,
            body: #"{"message":"Resource not accessible by integration"}"#
        ))
        let composer = composer(github)
        try fill(composer)
        #expect(await !composer.submit(.approve, against: diff))
        guard case .failed(.noPermission) = composer.phase else {
            Issue.record("Expected a permission error, got \(composer.phase)")
            return
        }
        let kept = self.composer(github).draft
        #expect(kept.replies.isEmpty)
        #expect(kept.comments.count == 2)
        #expect(kept.summary == "Two things")
    }

    @Test func checksTheReviewBeforeCallingGitHub() async {
        let github = ScriptedGitHub()
        let composer = composer(github)
        #expect(await !composer.submit(.comment, against: diff))
        #expect(composer.phase == .failed(.emptyReview))
        composer.addComment("x", path: "Sources/A.swift", anchor: PatchAnchor(side: .right, line: 42))
        #expect(await !composer.submit(.requestChanges, against: diff))
        #expect(composer.phase == .failed(.summaryRequired))
        composer.addComment("y", path: "Sources/A.swift", anchor: PatchAnchor(side: .right, line: 99))
        #expect(await !composer.submit(.approve, against: diff))
        #expect(composer.phase == .failed(.linesNotInDiff(count: 1)))
        #expect(await github.calls.isEmpty)
        composer.dismissStatus()
        #expect(composer.phase == .idle)
    }

    @Test func aCommentWithOnlyRepliesPostsNoReview() async {
        let github = ScriptedGitHub()
        await github.route("GET", pulls, .init(status: 200, body: pullJSON))
        await github.route("POST", "\(pulls)/comments/501/replies", .init(status: 201, body: replyJSON))
        let composer = composer(github)
        composer.addReply("agreed", to: thread)
        #expect(await composer.submit(.comment, against: diff))
        #expect(await github.calls == ["GET \(pulls)", "POST \(pulls)/comments/501/replies"])
        #expect(composer.orphanedReplies(in: diff).isEmpty)
    }
}
