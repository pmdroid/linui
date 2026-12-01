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
        let transport = try CannedTransport(status: 200, body: fixture("inbox.json"), headers: [
            "X-RateLimit-Requests-Remaining": "4999",
            "X-Complexity": "151",
        ])
        let client = makeClient(transport)

        let result = try await client.fetchInbox()
        #expect(result.items.count == 6)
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
        #expect((json["query"] as? String)?.contains("inboxNotifications(first: $first)") == true)
        #expect((json["variables"] as? [String: Any])?["first"] as? Int == 25)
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
        let inbox = try #require(String(bytes: fixture("inbox.json"), encoding: .utf8))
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
