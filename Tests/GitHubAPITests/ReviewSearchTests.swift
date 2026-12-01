import Foundation
@testable import GitHubAPI
import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct PullRequestSearchTests {
    @Test func requestsAskForOpenPullRequestsSortedByUpdate() throws {
        let request = try #require(PullRequestSearch.request(
            for: .reviewRequested,
            page: 2,
            etag: "W/\"abc\""
        ))
        let url = try #require(request.url)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
        #expect(url.host == "api.github.com")
        #expect(url.path == "/search/issues")
        #expect(values["q"] == "is:pr is:open archived:false review-requested:@me")
        #expect(values["sort"] == "updated")
        #expect(values["order"] == "desc")
        #expect(values["per_page"] == "100")
        #expect(values["page"] == "2")
        // GitHubAuthorizedTransport adds the token.
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "LinUI")
        #expect(request.value(forHTTPHeaderField: "If-None-Match") == "W/\"abc\"")
        #expect(PullRequestSearch.query(for: .authored) == "is:pr is:open archived:false author:@me")
    }

    @Test func decoderKeepsPullRequestsAndSkipsIssues() throws {
        let page = try PullRequestSearchDecoder.decode(githubFixture("search-review-requested.json"))
        #expect(page.totalCount == 3)
        #expect(page.itemCount == 3)
        #expect(!page.incompleteResults)
        #expect(page.pullRequests.map(\.key.id) == ["northwind/atlas-sync#1287", "northwind/billing#442"])

        let sync = page.pullRequests[0]
        #expect(sync.title == "fix: resolve conflicts with vector clocks")
        #expect(sync.author.displayName == "maya-chen")
        #expect(sync.author.avatarURL?.host == "avatars.githubusercontent.com")
        #expect(sync.commentCount == 4)
        #expect(sync.labels == [IssueLabel(name: "sync", color: "#5e6ad2")])
        #expect(!sync.isDraft)
        #expect(sync.updatedAt == Date(timeIntervalSince1970: 1_796_060_040))

        let billing = page.pullRequests[1]
        #expect(billing.isDraft)
        #expect(billing.author.displayName == "ghost")
    }

    @Test func malformedSearchThrows() {
        #expect(throws: GitHubDecodingError.self) {
            try PullRequestSearchDecoder.decode(Data("{}".utf8))
        }
    }
}

struct GitHubRateLimitHeadersTests {
    @Test func readsTheBudgetInAnyCase() throws {
        let budget = try #require(GitHubRateLimitHeaders.budget(from: [
            "X-RateLimit-Limit": "30",
            "x-ratelimit-remaining": "12",
            "X-RateLimit-Used": "18",
            "X-RateLimit-Reset": "1796060100",
            "X-RateLimit-Resource": "search",
        ]))
        #expect(budget == GitHubRateBudget(
            resource: "search",
            limit: 30,
            remaining: 12,
            used: 18,
            resetAt: Date(timeIntervalSince1970: 1_796_060_100)
        ))
        #expect(GitHubRateLimitHeaders.budget(from: ["Content-Type": "application/json"]) == nil)
        #expect(budget.exhaustedUntil(cost: 2) == nil)
        #expect(GitHubRateBudget(remaining: 1, resetAt: budget.resetAt).exhaustedUntil(cost: 2) == budget
            .resetAt)
    }

    @Test func retryAfterAcceptsSecondsAndHTTPDates() {
        let now = Date(timeIntervalSince1970: 1_796_060_000)
        #expect(GitHubRateLimitHeaders.retryAfter(from: ["Retry-After": "60"], now: now) == 60)
        #expect(GitHubRateLimitHeaders.retryAfter(from: ["retry-after": "-5"], now: now) == 0)
        let httpDate = ["Retry-After": "Mon, 30 Nov 2026 17:35:20 GMT"]
        #expect(GitHubRateLimitHeaders.retryAfter(from: httpDate, now: now) == 120)
        #expect(GitHubRateLimitHeaders.retryAfter(from: ["Retry-After": "soon"], now: now) == nil)
        #expect(GitHubRateLimitHeaders.retryAfter(from: [:], now: now) == nil)
    }

    @Test func tellsRateLimitsFromPermissionErrors() {
        #expect(GitHubRateLimitHeaders.isRateLimited(status: 429, headers: [:], message: nil))
        #expect(GitHubRateLimitHeaders.isRateLimited(
            status: 403,
            headers: ["X-RateLimit-Remaining": "0"],
            message: nil
        ))
        #expect(GitHubRateLimitHeaders.isRateLimited(
            status: 403,
            headers: ["Retry-After": "60"],
            message: nil
        ))
        #expect(GitHubRateLimitHeaders.isRateLimited(
            status: 403,
            headers: [:],
            message: "You have exceeded a secondary rate limit."
        ))
        #expect(!GitHubRateLimitHeaders.isRateLimited(
            status: 403,
            headers: ["X-RateLimit-Remaining": "4000"],
            message: "Resource not accessible by integration"
        ))
        #expect(!GitHubRateLimitHeaders.isRateLimited(status: 500, headers: [:], message: "rate limit"))
    }
}

struct GitHubReviewClientTests {
    @Test func fetchesBothTabsPagesThroughAndReportsTheBudget() async throws {
        let transport = FakeGitHubTransport { request in
            let query = request.queryValue("q") ?? ""
            let page = Int(request.queryValue("page") ?? "1") ?? 1
            if query.contains("user-review-requested") {
                return .json(searchBody(total: 1, numbers: [3]), remaining: 25)
            }
            if query.contains("review-requested") {
                let numbers = page == 1 ? Array(1 ... 100) : [100, 101, 102]
                return .json(searchBody(total: 102, numbers: numbers), remaining: 29 - page)
            }
            return .json(searchBody(total: 1, numbers: [500]), remaining: 26)
        }
        let client = GitHubReviewClient(transport: transport)
        let result = try await client.fetchReviews()
        #expect(result.reviewRequested.count == 102)
        #expect(Set(result.reviewRequested.map(\.key)).count == 102)
        #expect(result.authored.map(\.key.number) == [500])
        #expect(result.directReviewRequested == [PullRequestKey(
            owner: "northwind",
            repo: "atlas-sync",
            number: 3
        )])
        #expect(result.requestCount == 4)
        #expect(result.budget?.remaining == 25)
        #expect(result.changed)
        #expect(await transport.requests.map { $0.queryValue("page") } == ["1", "2", "1", "1"])
        #expect(await transport.requests.last?.queryValue("q")
            == "is:pr is:open archived:false user-review-requested:@me")
    }

    @Test func aSecondPollSendsTheETagAndReusesTheListOn304() async throws {
        let transport = FakeGitHubTransport { request in
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-1\"" {
                return FakeResponse(status: 304, body: Data(), headers: ["X-RateLimit-Remaining": "28"])
            }
            return .json(searchBody(total: 1, numbers: [7]), remaining: 29, etag: "\"etag-1\"")
        }
        let client = GitHubReviewClient(transport: transport)
        _ = try await client.fetchReviews()
        let second = try await client.fetchReviews()
        #expect(!second.changed)
        #expect(second.reviewRequested.map(\.key.number) == [7])
        #expect(second.authored.map(\.key.number) == [7])
        #expect(second.directReviewRequested?.map(\.number) == [7])
        #expect(second.requestCount == 3)
        let sent = await transport.requests.map { $0.value(forHTTPHeaderField: "If-None-Match") }
        #expect(sent == [nil, nil, nil, "\"etag-1\"", "\"etag-1\"", "\"etag-1\""])

        await client.resetCache()
        _ = try await client.fetchReviews()
        #expect(await transport.requests.suffix(3)
            .allSatisfy { $0.value(forHTTPHeaderField: "If-None-Match") == nil })
    }

    @Test func incompleteSearchesAreNotCached() async throws {
        let transport = FakeGitHubTransport { _ in
            .json(searchBody(total: 1, numbers: [7], incomplete: true), remaining: 29, etag: "\"etag-1\"")
        }
        let client = GitHubReviewClient(transport: transport)
        _ = try await client.fetchReviews()
        _ = try await client.fetchReviews()
        #expect(await transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "If-None-Match") == nil })
    }

    @Test func mapsMissingTokensAndErrorAnswers() async {
        await expectFetch(GitHubReviewClient(transport: DisconnectedTransport()), throws: .notConnected)

        let reset = "1796060100"
        let cases: [(FakeResponse, ReviewFetchError)] = [
            (FakeResponse(status: 401, body: Data(), headers: [:]), .unauthorized),
            (
                FakeResponse(
                    status: 403,
                    body: Data(#"{"message":"API rate limit exceeded"}"#.utf8),
                    headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": reset]
                ),
                .rateLimited(
                    retryAfter: nil,
                    budget: GitHubRateBudget(
                        remaining: 0,
                        resetAt: Date(timeIntervalSince1970: 1_796_060_100)
                    )
                )
            ),
            (
                FakeResponse(status: 429, body: Data(), headers: ["Retry-After": "90"]),
                .rateLimited(retryAfter: 90, budget: nil)
            ),
            (
                FakeResponse(status: 422, body: Data(#"{"message":"Validation Failed"}"#.utf8), headers: [:]),
                .http(status: 422, message: "Validation Failed")
            ),
            (FakeResponse(status: 200, body: Data("{}".utf8), headers: [:]), .decoding(
                "Could not decode the pull request search."
            )),
        ]
        for (response, expected) in cases {
            let transport = FakeGitHubTransport { _ in response }
            await expectFetch(GitHubReviewClient(transport: transport), throws: expected)
        }
    }

    /// The built-in team review rule's inputs, in the shape GitHub's search
    /// returns them: northwind/atlas-sync#1287 asks me directly (it is in
    /// both searches), northwind/billing#442 only one of my teams.
    @Test func directSearchTellsTeamRequestsApart() async throws {
        let transport = FakeGitHubTransport { request in
            let query = request.queryValue("q") ?? ""
            let name = if query.contains("user-review-requested:@me") {
                "search-user-review-requested.json"
            } else if query.contains("review-requested:@me") {
                "search-review-requested.json"
            } else {
                "search-authored.json"
            }
            return .json((try? githubFixture(name)) ?? Data(), remaining: 20)
        }
        let result = try await GitHubReviewClient(transport: transport).fetchReviews()
        let direct = PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 1287)
        let team = PullRequestKey(owner: "northwind", repo: "billing", number: 442)
        #expect(result.reviewRequested.map(\.key) == [direct, team])
        #expect(result.directReviewRequested == [direct])

        let queue = ReviewQueueBuilder.queue(
            reviewRequested: result.reviewRequested,
            authored: result.authored,
            links: [],
            notifications: [],
            seen: ReviewSeenMarks(),
            directReviewRequested: result.directReviewRequested
        )
        #expect(queue.reviewRequested.map(\.route) == [.direct, .teamOnly])
        let filtered = InboxRuleEngine.filter(queue, rules: InboxRule.defaults)
        #expect(filtered.visible.reviewRequested.map(\.pullRequest.key) == [direct])
        #expect(filtered.muted.map(\.pullRequest.key) == [team])
        #expect(filtered.visible.unreadCount == 1)
    }

    @Test func aFailedOrPartialDirectSearchLeavesRequestsUnclassified() async throws {
        let answers: [FakeResponse] = [
            FakeResponse(status: 422, body: Data(#"{"message":"Validation Failed"}"#.utf8), headers: [:]),
            .json(searchBody(total: 1, numbers: [7], incomplete: true), remaining: 20),
            .json(searchBody(total: 1500, numbers: [7]), remaining: 20),
        ]
        for answer in answers {
            let transport = FakeGitHubTransport { request in
                if request.queryValue("q")?.contains("user-review-requested") == true {
                    return answer
                }
                return .json(searchBody(total: 1, numbers: [7]), remaining: 20)
            }
            let result = try await GitHubReviewClient(transport: transport).fetchReviews()
            #expect(result.reviewRequested.map(\.key.number) == [7])
            #expect(result.directReviewRequested == nil)
        }
    }

    private func expectFetch(_ client: GitHubReviewClient, throws expected: ReviewFetchError) async {
        do {
            _ = try await client.fetchReviews()
            Issue.record("Expected \(expected)")
        } catch let error as ReviewFetchError {
            #expect(error == expected)
        } catch {
            Issue.record("Unexpected \(error)")
        }
    }
}

struct FakeResponse: Sendable {
    var status: Int
    var body: Data
    var headers: [String: String]

    static func json(
        _ body: Data,
        remaining: Int,
        etag: String? = nil
    ) -> FakeResponse {
        var headers = [
            "Content-Type": "application/json",
            "X-RateLimit-Limit": "30",
            "X-RateLimit-Remaining": String(remaining),
            "X-RateLimit-Resource": "search",
        ]
        headers["ETag"] = etag
        return FakeResponse(status: 200, body: body, headers: headers)
    }
}

/// Throws what `GitHubAuthorizedTransport` throws without a GitHub account.
struct DisconnectedTransport: HTTPTransport {
    func send(_: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw GitHubTokenStoreError.notConnected
    }
}

actor FakeGitHubTransport: HTTPTransport {
    private let respond: @Sendable (URLRequest) -> FakeResponse
    private(set) var requests: [URLRequest] = []

    init(respond: @escaping @Sendable (URLRequest) -> FakeResponse) {
        self.respond = respond
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let fake = respond(request)
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: fake.status,
                  httpVersion: "HTTP/1.1",
                  headerFields: fake.headers
              )
        else {
            throw URLError(.badURL)
        }
        return (fake.body, response)
    }
}

extension URLRequest {
    func queryValue(_ name: String) -> String? {
        url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?
            .first { $0.name == name }?
            .value
    }
}

func searchBody(total: Int, numbers: [Int], incomplete: Bool = false) -> Data {
    let items = numbers.map { number in
        """
        {
          "html_url": "https://github.com/northwind/atlas-sync/pull/\(number)",
          "number": \(number),
          "title": "PR \(number)",
          "user": { "login": "maya" },
          "created_at": "2026-11-29T09:00:00Z",
          "updated_at": "2026-11-30T17:34:00Z",
          "pull_request": {}
        }
        """
    }
    let json = """
    {"total_count": \(total), "incomplete_results": \(incomplete), "items": [\(items.joined(separator: ","))]}
    """
    return Data(json.utf8)
}

func githubFixture(_ name: String, file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
        .appendingPathComponent(name)
    return try Data(contentsOf: url)
}
