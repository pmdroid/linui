import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct RateLimitHeadersTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func readsLinearBudgetHeadersCaseInsensitively() throws {
        let snapshot = try #require(RateLimitHeaders.snapshot(from: [
            "X-RateLimit-Requests-Limit": "5000",
            "x-ratelimit-requests-remaining": "4940",
            "X-RATELIMIT-REQUESTS-RESET": "1800003600000",
            "X-RateLimit-Complexity-Limit": "2000000",
            "X-RateLimit-Complexity-Remaining": "1999880",
            "X-RateLimit-Complexity-Reset": "1800003600",
            "X-Complexity": "120",
            "Content-Type": "application/json",
        ]))
        #expect(snapshot.requestsLimit == 5000)
        #expect(snapshot.requestsRemaining == 4940)
        #expect(snapshot.requestsResetAt == Date(timeIntervalSince1970: 1_800_003_600))
        #expect(snapshot.complexityLimit == 2_000_000)
        #expect(snapshot.complexityRemaining == 1_999_880)
        #expect(snapshot.complexityResetAt == Date(timeIntervalSince1970: 1_800_003_600))
        #expect(snapshot.queryComplexity == 120)
        #expect(snapshot.exhaustedUntil == nil)
    }

    @Test func missingHeadersGiveNoSnapshot() {
        #expect(RateLimitHeaders.snapshot(from: ["Content-Type": "application/json"]) == nil)
        #expect(RateLimitHeaders.snapshot(from: ["X-Complexity": "lots"]) == nil)
    }

    @Test func retryAfterAcceptsSecondsAndHTTPDates() {
        #expect(RateLimitHeaders.retryAfter(from: ["Retry-After": "120"], now: now) == 120)
        #expect(RateLimitHeaders.retryAfter(from: ["retry-after": " 7 "], now: now) == 7)
        #expect(RateLimitHeaders.retryAfter(from: ["Retry-After": "-5"], now: now) == 0)
        // 1_800_000_000 is Fri, 15 Jan 2027 08:00:00 GMT.
        let date = ["Retry-After": "Fri, 15 Jan 2027 08:01:30 GMT"]
        #expect(RateLimitHeaders.retryAfter(from: date, now: now) == 90)
        #expect(RateLimitHeaders.retryAfter(from: ["Retry-After": "soon"], now: now) == nil)
        #expect(RateLimitHeaders.retryAfter(from: [:], now: now) == nil)
    }
}

struct LinearInboxClientTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func sendsOneQueryAndReturnsRowsWithTheBudget() async throws {
        let transport = try CannedTransport(status: 200, body: lastPage(fixture("inbox.json")), headers: [
            "X-RateLimit-Requests-Remaining": "4999",
            "X-Complexity": "151",
        ])
        let client = makeClient(transport)

        let result = try await client.fetchInbox()
        #expect(result.items.count == 6)
        let issue = try #require(result.items.first { $0.id == "n-issue" })
        #expect(issue.priority == 2)
        #expect(issue.priorityLabel == "High")
        let olderIssue = try #require(result.items.first { $0.id == "n-noproject" })
        #expect(olderIssue.priority == nil)
        #expect(InboxGrouping.priority.key(for: olderIssue) == .issuePriority(0))
        #expect(result.rateLimit?.requestsRemaining == 4999)
        #expect(result.rateLimit?.queryComplexity == 151)

        let requests = await transport.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url == LinearEndpoint.graphql)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try #require(json["query"] as? String)
        #expect(query.contains("inboxNotifications(first: $first, after: $after)"))
        #expect(query.contains("__typename"))
        #expect(query.contains("priority priorityLabel"))
        #expect(query.contains("fragment LinUIProject on Project"))
        let variables = try #require(json["variables"] as? [String: Any])
        #expect(variables["first"] as? Int == 25)
        #expect(variables["after"] is NSNull)
    }

    @Test func followsEveryCursorPastTheFirstFifty() async throws {
        let transport = ScriptedTransport { after in
            switch after {
            case nil:
                .init(
                    status: 200,
                    body: pageJSON(ids: (0 ..< 50).map { "n-\($0)" }, next: "c1"),
                    headers: ["X-RateLimit-Requests-Remaining": "4999"]
                )
            case "c1":
                .init(
                    status: 200,
                    body: pageJSON(ids: (50 ..< 100).map { "n-\($0)" }, next: "c2"),
                    headers: ["X-RateLimit-Requests-Remaining": "4998"]
                )
            case "c2":
                .init(
                    status: 200,
                    body: pageJSON(ids: (100 ..< 120).map { "n-\($0)" }, next: nil),
                    headers: ["X-RateLimit-Requests-Remaining": "4997"]
                )
            default:
                .init(status: 500, body: "{}", headers: [:])
            }
        }
        let client = LinearInboxClient(transport: transport)

        let result = try await client.fetchInbox()

        #expect(result.items.count == 120)
        #expect(result.items.first?.id == "n-0")
        #expect(result.items.last?.id == "n-119")
        #expect(result.rateLimit?.requestsRemaining == 4997)
        let sent = await transport.sent
        #expect(sent.map(\.after) == [nil, "c1", "c2"])
        #expect(sent.allSatisfy { $0.first == 50 })
        let outline = InboxOrganizer.outline(for: result.items)
        #expect(outline.all.unreadCount == 120)
        #expect(outline.noProject?.items.count == 120)
    }

    @Test func rateLimitOnALaterPageStopsThePoll() async {
        let transport = ScriptedTransport { after in
            after == nil
                ? .init(status: 200, body: pageJSON(ids: ["a"], next: "c1"), headers: [:])
                : .init(
                    status: 429,
                    body: #"{"errors":[{"message":"Slow down"}]}"#,
                    headers: ["Retry-After": "30"]
                )
        }
        let error = await #expect(throws: RateLimitedError.self) {
            try await LinearInboxClient(transport: transport).fetchInbox()
        }
        #expect(error?.retryAfter == 30)
    }

    @Test func http429BecomesRateLimitedWithRetryAfter() async throws {
        let body = Data(#"{"errors":[{"message":"Rate limit exceeded"}]}"#.utf8)
        let transport = CannedTransport(status: 429, body: body, headers: [
            "Retry-After": "42",
            "X-RateLimit-Requests-Remaining": "0",
            "X-RateLimit-Requests-Reset": "1800000900000",
        ])
        let error = await #expect(throws: RateLimitedError.self) {
            try await makeClient(transport).fetchInbox()
        }
        #expect(error?.retryAfter == 42)
        #expect(error?.snapshot?.requestsRemaining == 0)
        #expect(error?.snapshot?.exhaustedUntil == now.addingTimeInterval(900))
    }

    @Test func ratelimitedGraphQLErrorBecomesRateLimited() async throws {
        let body = Data(#"""
        {"errors":[{"message":"Rate limit exceeded","extensions":{"code":"RATELIMITED","type":"ratelimited"}}]}
        """#.utf8)
        let transport = CannedTransport(status: 400, body: body, headers: [:])
        let error = await #expect(throws: RateLimitedError.self) {
            try await makeClient(transport).fetchInbox()
        }
        #expect(error?.retryAfter == nil)
        #expect(error?.snapshot == nil)
    }

    @Test func otherHTTPErrorsKeepTheirStatusAndMessage() async throws {
        let body = Data(#"{"errors":[{"message":"Authentication required"}]}"#.utf8)
        let transport = CannedTransport(status: 401, body: body, headers: [:])
        let error = await #expect(throws: LinearHTTPError.self) {
            try await makeClient(transport).fetchInbox()
        }
        #expect(error == LinearHTTPError(statusCode: 401, message: "Authentication required"))
        #expect(error?.localizedDescription == "Authentication required")
    }

    private func makeClient(_ transport: CannedTransport) -> LinearInboxClient {
        let now = now
        return LinearInboxClient(transport: transport, pageSize: 25, now: { now })
    }

    @Test func authorizedTransportAddsTheStoredBearerToken() async throws {
        let inbox = try #require(String(bytes: lastPage(fixture("inbox.json")), encoding: .utf8))
        let http = FakeHTTP { _ in (200, inbox) }
        let tokens = OAuthTokens(
            accessToken: "access-1",
            refreshToken: "refresh-1",
            expiresAt: now.addingTimeInterval(86400)
        )
        let now = now
        let store = TokenStore(
            persistence: InMemoryTokenPersistence(tokens),
            client: OAuthTokenClient(clientID: "client-1", transport: http, now: { now }),
            now: { now }
        )
        try await store.restore()
        let client = LinearInboxClient(transport: AuthorizedTransport(tokenStore: store, base: http))

        let result = try await client.fetchInbox()
        #expect(result.items.count == 6)
        #expect(http.requests(to: LinearEndpoint.graphql).map(\.bearerToken) == ["access-1"])
    }
}

/// The fixture with `hasNextPage: false`, so one request is the whole inbox.
private func lastPage(_ data: Data) throws -> Data {
    let text = try #require(String(bytes: data, encoding: .utf8))
    return Data(text.replacingOccurrences(of: #""hasNextPage": true"#, with: #""hasNextPage": false"#).utf8)
}

private func pageJSON(ids: [String], next: String?) -> String {
    let nodes = ids.enumerated().map { offset, id in
        let seconds = 59 - (offset % 60)
        return """
        {"__typename":"IssueNotification","id":"\(id)","type":"issueComment","category":"commentsAndReplies",
         "readAt":null,"createdAt":"2026-11-30T12:00:\(String(format: "%02d", seconds))Z",
         "issue":{"id":"issue-\(id)","identifier":"ARC-1","title":"T","project":null}}
        """
    }
    let cursor = next.map { "\"\($0)\"" } ?? "null"
    return """
    {"data":{"inboxNotifications":{"pageInfo":{"hasNextPage":\(next != nil),"endCursor":\(cursor)},
    "nodes":[\(nodes.joined(separator: ","))]}}}
    """
}

/// Answers each inbox request by its `after` variable and records the variables sent.
private actor ScriptedTransport: HTTPTransport {
    struct Variables: Decodable {
        var first: Int
        var after: String?
    }

    struct Reply {
        var status: Int
        var body: String
        var headers: [String: String] = [:]
    }

    private let reply: @Sendable (String?) -> Reply
    private(set) var sent: [Variables] = []

    init(reply: @escaping @Sendable (String?) -> Reply) {
        self.reply = reply
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        struct Body: Decodable {
            var variables: Variables
        }
        let variables = try JSONDecoder().decode(Body.self, from: request.httpBody ?? Data()).variables
        sent.append(variables)
        let answer = reply(variables.after)
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: answer.status,
                  httpVersion: "HTTP/1.1",
                  headerFields: answer.headers
              )
        else {
            throw URLError(.badURL)
        }
        return (Data(answer.body.utf8), response)
    }
}

private actor CannedTransport: HTTPTransport {
    private let status: Int
    private let body: Data
    private let headers: [String: String]
    private(set) var requests: [URLRequest] = []

    init(status: Int, body: Data, headers: [String: String]) {
        self.status = status
        self.body = body
        self.headers = headers
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: status,
                  httpVersion: "HTTP/1.1",
                  headerFields: headers
              )
        else {
            throw URLError(.badURL)
        }
        return (body, response)
    }
}
