import Foundation
import LinearAPI
import LinearGraphQL
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct LinearClientTests {
    /// Headers Finear sent with the recorded inbox response.
    static let inboxHeaders = [
        "Content-Type": "application/json;charset=utf-8",
        "X-Complexity": "82",
        "X-RateLimit-Requests-Limit": "2500",
        "X-RateLimit-Requests-Remaining": "2498",
        "X-RateLimit-Requests-Reset": "1796090312908",
        "X-RateLimit-Complexity-Limit": "3000000",
        "X-RateLimit-Complexity-Remaining": "2999858",
        "X-RateLimit-Complexity-Reset": "1796090312908",
    ]

    /// Status, headers and body Finear sent once the hourly request budget was spent.
    static let rateLimitedHeaders = [
        "Content-Type": "application/json;charset=utf-8",
        "X-Complexity": "81",
        "X-RateLimit-Requests-Limit": "2500",
        "X-RateLimit-Requests-Remaining": "0",
        "X-RateLimit-Requests-Reset": "1796088820043",
        "X-RateLimit-Complexity-Limit": "3000000",
        "X-RateLimit-Complexity-Remaining": "3000000",
        "X-RateLimit-Complexity-Reset": "1796088820043",
        "Retry-After": "3600",
    ]
    static let rateLimitedBody = Data(
        #"{"errors":[{"message":"Rate limit exceeded","extensions":{"code":"RATELIMITED","type":"ratelimited"}}]}"#
            .utf8
    )

    /// What api.linear.app returned for an invalid bearer token.
    static let unauthorizedBody = Data(#"""
    {"errors":[{"message":"Authentication required, not authenticated","extensions":{"type":"authentication error",\#
    "code":"AUTHENTICATION_ERROR","statusCode":401,"userError":true,\#
    "userPresentableMessage":"You need to authenticate to access this operation.","meta":{},"http":{"status":401}}}]}
    """#.utf8)

    @Test func fetchSendsTheBearerTokenAndReturnsTypedData() async throws {
        let api = try RecordedTransport([
            .init(status: 200, headers: Self.inboxHeaders, body: fixtureData("inbox.json")),
        ])
        let tokenStore = try await signedInTokenStore(accessToken: "lin_oauth_test")
        let client = LinearClient(tokenStore: tokenStore, transport: api)

        let data = try await client.fetch(LinearSchema.InboxQuery(first: 50, after: nil))
        #expect(data.inboxNotifications.nodes.count == 4)

        let request = try #require(await api.requests.first)
        #expect(request.url == LinearEndpoint.graphql)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lin_oauth_test")
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["operationName"] as? String == "Inbox")
        #expect((json["variables"] as? [String: Any])?["first"] as? Int == 50)
        #expect((json["query"] as? String)?.contains("fragment InboxNotification on Notification") == true)

        let rateLimit = try #require(await client.latestRateLimit)
        #expect(rateLimit.requestsRemaining == 2498)
        #expect(rateLimit.complexityRemaining == 2_999_858)
        #expect(rateLimit.queryComplexity == 82)
    }

    @Test func signedOutFailsBeforeAnyRequest() async throws {
        let api = RecordedTransport([])
        let tokenStore = TokenStore(persistence: MemoryTokenPersistence(), client: unusedOAuthClient())
        let client = LinearClient(tokenStore: tokenStore, transport: api)

        await #expect(throws: TokenStoreError.signedOut) {
            try await client.fetch(LinearSchema.InboxQuery(first: 50, after: nil))
        }
        #expect(await api.requests.isEmpty)
    }

    @Test func mutationsDecodeTheirPayload() async throws {
        let api = try RecordedTransport([
            .init(status: 200, headers: Self.inboxHeaders, body: fixtureData("update-notification.json")),
        ])
        let client = LinearClient(transport: api)

        let data = try await client.perform(LinearSchema.UpdateNotificationMutation(
            id: "10000000-0000-4000-8000-000000000152",
            input: .init(readAt: "2026-12-01T09:30:00.000Z")
        ))
        #expect(data.notificationUpdate.success)
        #expect(data.notificationUpdate.notification.fragments.notificationState
            .readAt == "2026-12-01T09:30:00.000Z")

        let request = try #require(await api.requests.first)
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let input = (json["variables"] as? [String: Any])?["input"] as? [String: Any]
        #expect(input?["readAt"] as? String == "2026-12-01T09:30:00.000Z")
    }

    @Test func status401IsUnauthorized() async throws {
        let api = RecordedTransport([
            .init(status: 401, headers: ["Content-Type": "application/json"], body: Self.unauthorizedBody),
        ])
        let client = LinearClient(transport: api)

        await #expect(throws: LinearClientError.unauthorized(
            message: "You need to authenticate to access this operation."
        )) {
            try await client.fetch(LinearSchema.InboxQuery(first: 50, after: nil))
        }
    }

    @Test func status429IsRateLimitedWithTheHeaders() async throws {
        let api = RecordedTransport([
            .init(status: 429, headers: Self.rateLimitedHeaders, body: Self.rateLimitedBody),
        ])
        let client = LinearClient(transport: api)

        do {
            _ = try await client.fetch(LinearSchema.InboxQuery(first: 50, after: nil))
            Issue.record("Expected a rate-limit error")
        } catch let LinearClientError.rateLimited(rateLimit, message) {
            #expect(message == "Rate limit exceeded")
            #expect(rateLimit.retryAfter == 3600)
            #expect(rateLimit.snapshot?.requestsRemaining == 0)
            #expect(rateLimit.snapshot?.exhaustedUntil == Date(timeIntervalSince1970: 1_796_088_820.043))
        }
        #expect(await client.latestRateLimit?.requestsRemaining == 0)
    }

    @Test func errorsWithoutDataThrowGraphQL() async throws {
        let body = Data(
            #"{"data":null,"errors":[{"message":"Entity not found","extensions":{"code":"INVALID_INPUT"}}]}"#
                .utf8
        )
        let api = RecordedTransport([.init(status: 200, headers: [:], body: body)])
        let client = LinearClient(transport: api)

        await #expect(throws: LinearClientError.graphQL([
            LinearGraphQLErrorDetail(message: "Entity not found", code: "INVALID_INPUT"),
        ])) {
            try await client.fetch(LinearSchema.IssueDetailQuery(id: "missing"))
        }
    }
}

/// Replays recorded HTTP responses in order and keeps every request it received.
actor RecordedTransport: HTTPTransport {
    struct Reply {
        var status: Int
        var headers: [String: String]
        var body: Data
    }

    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Reply]) {
        self.replies = replies
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !replies.isEmpty else {
            throw URLError(.resourceUnavailable)
        }
        let reply = replies.removeFirst()
        guard let response = HTTPURLResponse(
            url: request.url ?? LinearEndpoint.graphql,
            statusCode: reply.status,
            httpVersion: "HTTP/1.1",
            headerFields: reply.headers
        ) else {
            throw URLError(.badServerResponse)
        }
        return (reply.body, response)
    }
}

final class MemoryTokenPersistence: TokenPersistence, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: OAuthTokens?

    func load() throws -> OAuthTokens? {
        lock.withLock { tokens }
    }

    func save(_ tokens: OAuthTokens) throws {
        lock.withLock { self.tokens = tokens }
    }

    func delete() throws {
        lock.withLock { tokens = nil }
    }
}

/// An OAuth client whose token endpoint is never reached in these tests.
func unusedOAuthClient() -> OAuthTokenClient {
    OAuthTokenClient(clientID: "test-client", transport: RecordedTransport([]))
}

func signedInTokenStore(accessToken: String) async throws -> TokenStore {
    let store = TokenStore(persistence: MemoryTokenPersistence(), client: unusedOAuthClient())
    try await store.signIn(with: OAuthTokens(
        accessToken: accessToken,
        refreshToken: "refresh-token",
        expiresAt: Date().addingTimeInterval(86400)
    ))
    return store
}
