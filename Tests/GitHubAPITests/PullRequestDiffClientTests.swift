import Foundation
@testable import GitHubAPI
import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Answers GitHub requests from canned routes and records what was sent.
private actor FakeGitHub: HTTPTransport {
    struct Reply {
        var status: Int
        var body: Data
        var headers: [String: String] = [:]
    }

    private var routes: [String: Reply] = [:]
    private(set) var requests: [URLRequest] = []

    func route(_ pathAndQuery: String, _ reply: Reply) {
        routes[pathAndQuery] = reply
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard let url = request.url else {
            throw URLError(.badURL)
        }
        let key = url.path + (url.query.map { "?\($0)" } ?? "")
        let reply = routes[key] ?? Reply(status: 404, body: Data(#"{"message":"Not Found"}"#.utf8))
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: reply.status,
            httpVersion: "HTTP/1.1",
            headerFields: reply.headers
        ) else {
            throw URLError(.badServerResponse)
        }
        return (reply.body, response)
    }

    var paths: [String] {
        requests.compactMap { request in
            request.url.map { $0.path + ($0.query.map { "?\($0)" } ?? "") }
        }
    }
}

struct PullRequestDiffClientTests {
    private let ref = SamplePullRequest.ref
    private let pulls = "/repos/northwind/atlas-sync/pulls/1287"

    private func client(_ transport: any HTTPTransport) -> PullRequestDiffClient {
        PullRequestDiffClient(transport: transport, now: { Date(timeIntervalSince1970: 1000) })
    }

    private func json(_ text: String) -> FakeGitHub.Reply {
        FakeGitHub.Reply(status: 200, body: Data(text.utf8))
    }

    private func routeHappyPath(_ fake: FakeGitHub) async throws {
        try await fake.route(pulls, FakeGitHub.Reply(status: 200, body: fixture("pull.json")))
        try await fake.route(
            "\(pulls)/files?per_page=100",
            FakeGitHub.Reply(
                status: 200,
                body: fixture("pull-files.json"),
                headers: ["Link": "<https://api.github.com\(pulls)/files?per_page=100&page=2>; rel=\"next\", "
                    + "<https://api.github.com\(pulls)/files?per_page=100&page=2>; rel=\"last\""]
            )
        )
        try await fake.route(
            "\(pulls)/files?per_page=100&page=2",
            FakeGitHub.Reply(status: 200, body: fixture("pull-files-kinds.json"))
        )
        try await fake.route("\(pulls)/comments?per_page=100", FakeGitHub.Reply(
            status: 200,
            body: fixture("review-comments.json")
        ))
        try await fake.route("\(pulls)/reviews?per_page=100", FakeGitHub.Reply(
            status: 200,
            body: fixture("reviews.json")
        ))
    }

    @Test func loadsMetadataAllFilePagesCommentsAndReviews() async throws {
        let fake = FakeGitHub()
        try await routeHappyPath(fake)
        let snapshot = try await client(fake).load(ref)
        #expect(snapshot.metadata.title == "fix: resolve conflicts with vector clocks")
        #expect(snapshot.files.count == 6)
        #expect(snapshot.files.last?.filename == "Tests/Fixtures/huge.json")
        #expect(!snapshot.filesTruncated)
        #expect(snapshot.comments.count == 4)
        #expect(snapshot.reviews.count == 2)
        // No check runs routed: the load succeeds without a CI badge.
        #expect(snapshot.checks == nil)
        let paths = await fake.paths
        #expect(paths.first == pulls)
        #expect(paths.count == 6)
        #expect(paths.contains("/repos/northwind/atlas-sync/commits/9f3c2e1/check-runs?per_page=100"))
    }

    @Test func readsTheHeadCommitsCheckRuns() async throws {
        let fake = FakeGitHub()
        try await routeHappyPath(fake)
        await fake.route("/repos/northwind/atlas-sync/commits/9f3c2e1/check-runs?per_page=100", json("""
        {"total_count": 4, "check_runs": [
          {"status": "completed", "conclusion": "success"},
          {"status": "completed", "conclusion": "skipped"},
          {"status": "completed", "conclusion": "failure"},
          {"status": "in_progress", "conclusion": null}
        ]}
        """))
        let snapshot = try await client(fake).load(ref)
        let checks = try #require(snapshot.checks)
        #expect(checks == PullRequestChecks(total: 4, passed: 2, failed: 1))
        #expect(checks.pending == 1)
        #expect(checks.state == .failing)
        #expect(PullRequestDiff(snapshot).checks == checks)
    }

    @Test func forbiddenCheckRunsDontFailTheLoad() async throws {
        let fake = FakeGitHub()
        try await routeHappyPath(fake)
        await fake.route(
            "/repos/northwind/atlas-sync/commits/9f3c2e1/check-runs?per_page=100",
            FakeGitHub.Reply(
                status: 403,
                body: Data(#"{"message":"Resource not accessible by integration"}"#.utf8)
            )
        )
        let snapshot = try await client(fake).load(ref)
        #expect(snapshot.checks == nil)
        #expect(snapshot.files.count == 6)
    }

    @Test func sendsGitHubHeadersAndLeavesTheTokenToTheTransport() async throws {
        let fake = FakeGitHub()
        try await routeHappyPath(fake)
        _ = try await client(fake).load(ref)
        let request = try #require(await fake.requests.first)
        // GitHubAuthorizedTransport adds and refreshes the token.
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
    }

    @Test func stopsAtThePageCapAndSaysSo() async throws {
        let fake = FakeGitHub()
        try await fake.route(pulls, FakeGitHub.Reply(status: 200, body: fixture("pull.json")))
        let next = "<https://api.github.com\(pulls)/files?per_page=100>; rel=\"next\""
        try await fake.route("\(pulls)/files?per_page=100", FakeGitHub.Reply(
            status: 200,
            body: fixture("pull-files.json"),
            headers: ["Link": next]
        ))
        await fake.route("\(pulls)/comments?per_page=100", json("[]"))
        await fake.route("\(pulls)/reviews?per_page=100", json("[]"))
        let snapshot = try await client(fake).load(ref)
        #expect(snapshot.filesTruncated)
        #expect(snapshot.files.count == 2 * PullRequestDiffClient.maxPages)
    }

    @Test func notFoundWithATokenMeansNoRepositoryAccess() async throws {
        let fake = FakeGitHub()
        let error = await #expect(throws: PullRequestLoadError.self) {
            try await client(fake).load(ref)
        }
        #expect(error == .noAccess(message: "Not Found"))
        #expect(error?.title == "No access to this repository")
        #expect(error?.isAccessProblem == true)
        #expect(await fake.paths == [pulls])
    }

    @Test func withoutAGitHubAccountItAsksToConnect() async throws {
        let error = await #expect(throws: PullRequestLoadError.self) {
            try await client(DisconnectedTransport()).load(ref)
        }
        #expect(error == .notConnected)
        #expect(error?.title == "Connect GitHub to see this pull request")
        #expect(error?.needsGitHubConnection == true)
    }

    @Test func aRejectedTokenAsksToConnectAgain() async throws {
        let fake = FakeGitHub()
        await fake.route(
            pulls,
            FakeGitHub.Reply(status: 401, body: Data(#"{"message":"Bad credentials"}"#.utf8))
        )
        let error = await #expect(throws: PullRequestLoadError.self) {
            try await client(fake).load(ref)
        }
        #expect(error == .unauthorized)
        #expect(error?.needsGitHubConnection == true)
    }

    @Test func integrationWithoutPermissionIsNoAccess() async throws {
        let fake = FakeGitHub()
        await fake.route(pulls, FakeGitHub.Reply(
            status: 403,
            body: Data(#"{"message":"Resource not accessible by integration"}"#.utf8),
            headers: ["X-RateLimit-Remaining": "4999"]
        ))
        let error = await #expect(throws: PullRequestLoadError.self) {
            try await client(fake).load(ref)
        }
        #expect(error == .noAccess(message: "Resource not accessible by integration"))
        #expect(error?.needsGitHubConnection == false)
        #expect(error?.message.contains("Resource not accessible by integration") == true)
    }

    @Test func mapsUnauthorizedSSORateLimitAndServerErrors() {
        func classify(
            _ status: Int,
            _ headers: [String: String],
            _ body: String = "{}"
        ) -> PullRequestLoadError? {
            PullRequestLoadError(
                status: status,
                headers: { name in headers.first { $0.key.lowercased() == name.lowercased() }?.value },
                body: Data(body.utf8),
                now: Date(timeIntervalSince1970: 1000)
            )
        }
        #expect(classify(200, [:]) == nil)
        #expect(classify(401, [:]) == .unauthorized)
        #expect(classify(403, ["X-GitHub-SSO": "required; url=https://github.com/orgs/acme/sso?x=1"])
            == .ssoRequired(URL(string: "https://github.com/orgs/acme/sso?x=1")))
        #expect(classify(403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "5000"])
            == .rateLimited(resetAt: Date(timeIntervalSince1970: 5000)))
        #expect(classify(429, ["Retry-After": "60"]) ==
            .rateLimited(resetAt: Date(timeIntervalSince1970: 1060)))
        #expect(classify(403, [:], #"{"message":"You have exceeded a secondary rate limit."}"#)
            == .rateLimited(resetAt: nil))
        #expect(classify(502, [:], #"{"message":"Server Error"}"#) == .http(
            status: 502,
            message: "Server Error"
        ))
    }

    @Test func transportFailuresBecomeNetworkErrors() async {
        let failing = PullRequestDiffClient(transport: OfflineTransport())
        let error = await #expect(throws: PullRequestLoadError.self) {
            try await failing.load(SamplePullRequest.ref)
        }
        guard case .network = error else {
            Issue.record("Expected a network error, got \(String(describing: error))")
            return
        }
    }

    @Test func linkHeaderFindsOnlyTheNextPage() {
        let header = "<https://api.github.com/x?page=1>; rel=\"prev\", <https://api.github.com/x?page=3>; rel=\"next\""
        #expect(GitHubLinkHeader.nextURL(header)?.absoluteString == "https://api.github.com/x?page=3")
        #expect(GitHubLinkHeader.nextURL("<https://api.github.com/x?page=9>; rel=\"last\"") == nil)
        #expect(GitHubLinkHeader.nextURL(nil) == nil)
    }
}

private struct OfflineTransport: HTTPTransport {
    func send(_: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

struct LinkedPullRequestTests {
    private func linked(url: String, repository: String?, number: Int?) throws -> LinkedPullRequest {
        let attachment = try IssueAttachment(
            id: "att",
            title: "PR",
            subtitle: nil,
            url: #require(URL(string: url)),
            sourceType: "github",
            metadata: IssueAttachment.Metadata(number: number, repository: repository)
        )
        return try #require(LinkedPullRequest(attachment: attachment))
    }

    @Test func resolvesTheRefFromTheAttachmentURL() throws {
        let pullRequest = try linked(
            url: "https://github.com/northwind/atlas-sync/pull/1287/files",
            repository: nil,
            number: nil
        )
        #expect(PullRequestRef(linked: pullRequest) == SamplePullRequest.ref)
    }

    @Test func fallsBackToTheRepositoryMetadata() throws {
        let pullRequest = try linked(
            url: "https://github.com/northwind/billing/pulls?q=442",
            repository: "northwind/billing",
            number: 442
        )
        let ref = try #require(PullRequestRef(linked: pullRequest))
        #expect(ref.key == PullRequestKey(owner: "northwind", repo: "billing", number: 442))
        #expect(ref.url.absoluteString == "https://github.com/northwind/billing/pull/442")
    }

    @Test func needsARepository() throws {
        let pullRequest = try linked(url: "https://github.com/pulls", repository: nil, number: 7)
        #expect(PullRequestRef(linked: pullRequest) == nil)
    }
}

@MainActor
struct PullRequestReviewModelTests {
    private func store() -> ViewedFilesStore {
        let suite = "linui.tests.viewed.\(UUID().uuidString)"
        return ViewedFilesStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
    }

    @Test func loadsTheSampleAndRemembersViewedFilesByVersion() async throws {
        let store = store()
        let model = PullRequestReviewModel(ref: SamplePullRequest.ref, store: store) { _ in
            SamplePullRequest.snapshot()
        }
        #expect(model.phase == .loading)
        await model.load()
        let diff = try #require(model.diff)
        model.setViewed(true, for: diff.files[0])
        #expect(model.isViewed(diff.files[0]))
        #expect(model.viewedCount == 1)

        let reopened = PullRequestReviewModel(ref: SamplePullRequest.ref, store: store) { _ in
            var snapshot = SamplePullRequest.snapshot()
            snapshot.metadata.headSHA = "new-head"
            snapshot.files[0].patch = (snapshot.files[0].patch ?? "") + "\n+changed"
            return snapshot
        }
        await reopened.load()
        let changed = try #require(reopened.diff)
        #expect(!reopened.isViewed(changed.files[0]))
        #expect(reopened.viewedCount == 0)
    }

    @Test func showsTheLoadError() async {
        let model = PullRequestReviewModel(ref: SamplePullRequest.ref, store: store()) { _ in
            throw PullRequestLoadError.noAccess(message: nil)
        }
        await model.load()
        #expect(model.phase == .failed(.noAccess(message: nil)))
        #expect(model.diff == nil)
    }

    @Test func aMissingGitHubAccountShowsTheConnectState() async {
        let model = PullRequestReviewModel(ref: SamplePullRequest.ref, store: store()) { _ in
            throw GitHubTokenStoreError.notConnected
        }
        await model.load()
        #expect(model.phase == .failed(.notConnected))
    }

    @Test func theSampleHasOnePullRequest() async {
        let other = PullRequestRef(key: PullRequestKey(owner: "northwind", repo: "billing", number: 442))
        await #expect(throws: PullRequestLoadError.notInSample) {
            try await SamplePullRequest.load(other)
        }
    }
}

struct PullRequestCommitsTests {
    @Test func decodesRecordedCommits() throws {
        let commits = try PullRequestCommitsDecoder.decode(fixture("pull-commits.json"))

        #expect(commits.count == 4)
        #expect(commits[0].shortSHA == "f9fb722")
        #expect(commits[0].headline == "Add the optional APNs push relay server")
        #expect(commits[0].message.contains("Linear has no per-user inbox webhook"))
        #expect(commits[0].authorLogin == "paws-helper[bot]")
        #expect(commits[0].authoredAt == ISO8601DateFormatter().date(from: "2026-12-01T00:11:55Z"))
        #expect(commits.map(\.headline)
            .last == "Treat Linear's HTTP 400 RATELIMITED as a rate limit in the relay")
    }

    @Test func loadsEveryPageOfCommits() async throws {
        let fake = FakeGitHub()
        let pulls = "/repos/northwind/atlas-sync/pulls/1287"
        try await fake.route("\(pulls)/commits?per_page=100", FakeGitHub.Reply(
            status: 200,
            body: fixture("pull-commits.json"),
            headers: ["Link": "<https://api.github.com\(pulls)/commits?per_page=100&page=2>; rel=\"next\""]
        ))
        await fake.route("\(pulls)/commits?per_page=100&page=2", FakeGitHub.Reply(
            status: 200,
            body: Data(#"[{"sha": "abc1234def", "commit": {"message": "Last"}, "author": null}]"#.utf8)
        ))
        let client = PullRequestDiffClient(transport: fake)

        let commits = try await client.commits(SamplePullRequest.ref)

        #expect(commits.count == 5)
        #expect(commits.last == PullRequestCommit(sha: "abc1234def", message: "Last"))
        #expect(await fake.paths == ["\(pulls)/commits?per_page=100", "\(pulls)/commits?per_page=100&page=2"])
        let request = try #require(await fake.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func aMissingPullRequestFailsLikeTheDiff() async {
        let client = PullRequestDiffClient(transport: FakeGitHub())
        await #expect(throws: PullRequestLoadError.self) {
            try await client.commits(SamplePullRequest.ref)
        }
    }

    @Test func checksSummariseTheirRuns() throws {
        #expect(PullRequestChecks(runs: []) == nil)
        let passing = try #require(PullRequestChecks(runs: Array(
            repeating: PullRequestChecks.Run(status: "completed", conclusion: "success"),
            count: 14
        )))
        #expect(passing.state == .passing)
        #expect(passing.label == "Checks 14/14")
        let running = try #require(PullRequestChecks(runs: [
            PullRequestChecks.Run(status: "completed", conclusion: "neutral"),
            PullRequestChecks.Run(status: "queued"),
            PullRequestChecks.Run(status: "in_progress"),
        ]))
        #expect(running.state == .pending)
        #expect(running.label == "Checks 1/3 · 2 running")
        let failing = PullRequestChecks(total: 14, passed: 12, failed: 2)
        #expect(failing.label == "Checks 12/14 · 2 failing")
        #expect(SamplePullRequest.snapshot().checks?.label == "Checks 14/14")
    }
}
