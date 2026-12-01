import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct LinearHTTPError: Error, Equatable, Sendable, LocalizedError {
    public var statusCode: Int
    public var message: String

    public init(statusCode: Int, message: String) {
        self.statusCode = statusCode
        self.message = message
    }

    public var errorDescription: String? {
        message
    }
}

/// Fetches the first page of `inboxNotifications` for `PollScheduler`.
///
/// One poll is one request. Pass an `AuthorizedTransport` so requests carry
/// the bearer token. Rate-limit headers come back on every result.
/// HTTP 429, or a GraphQL error with code `RATELIMITED` (Linear sends those
/// with HTTP 400), throws `RateLimitedError` with the `Retry-After` value.
public struct LinearInboxClient: InboxFetching {
    private let transport: any HTTPTransport
    private let endpoint: URL
    private let pageSize: Int
    private let now: @Sendable () -> Date

    public init(
        transport: any HTTPTransport,
        endpoint: URL = LinearEndpoint.graphql,
        pageSize: Int = 50,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.endpoint = endpoint
        self.pageSize = pageSize
        self.now = now
    }

    /// Fields match `InboxNotificationsDecoder`. `category` is left out on
    /// purpose: Linear's `NotificationCategory` values (mentions, reviews, …)
    /// are not `InboxCategory` values, and the decoder infers the category
    /// from the issue, project, and pull request fields instead. The issue
    /// comment's `id` and `parent` let the detail pane reply in its thread.
    public static let inboxQuery = """
    query LinUIInbox($first: Int!) {
      inboxNotifications(first: $first) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id
          type
          category
          url
          readAt
          snoozedUntilAt
          createdAt
          actor { id displayName avatarUrl }
          ... on IssueNotification {
            reactionEmoji
            comment { ...LinUIComment parent { ...LinUIComment } }
            parentComment { ...LinUIComment }
            issue { id identifier title url project { id name url } }
          }
          ... on ProjectNotification {
            reactionEmoji
            comment { ...LinUIComment parent { ...LinUIComment } }
            parentComment { ...LinUIComment }
            project { id name url }
            projectUpdate { body url createdAt user { id displayName avatarUrl } }
          }
          ... on PullRequestNotification {
            pullRequestId
          }
        }
      }
    }

    fragment LinUIComment on Comment {
      id
      body
      url
      createdAt
      user { id displayName avatarUrl }
    }
    """

    public func fetchInbox() async throws -> InboxFetchResult {
        let request = try makeRequest()
        let (data, response) = try await transport.send(request)
        let headers = Self.headers(of: response)
        let snapshot = RateLimitHeaders.snapshot(from: headers)

        if response.statusCode == 429 || Self.isRateLimited(data) {
            throw RateLimitedError(
                retryAfter: RateLimitHeaders.retryAfter(from: headers, now: now()),
                snapshot: snapshot
            )
        }
        do {
            let page = try InboxNotificationsDecoder.decode(data)
            return InboxFetchResult(items: page.items, rateLimit: snapshot)
        } catch let error as LinearDecodingError where !(200 ..< 300).contains(response.statusCode) {
            throw LinearHTTPError(statusCode: response.statusCode, message: error.message)
        }
    }

    func makeRequest() throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = GraphQLRequest(query: Self.inboxQuery, variables: ["first": pageSize])
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    static func isRateLimited(_ data: Data) -> Bool {
        guard let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) else {
            return false
        }
        return envelope.errors?.contains { $0.extensions?.code == "RATELIMITED" } ?? false
    }

    static func headers(of response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                headers[key] = value
            }
        }
        return headers
    }
}

private struct GraphQLRequest: Encodable {
    var query: String
    var variables: [String: Int]
}

private struct ErrorEnvelope: Decodable {
    var errors: [ErrorEntry]?
}

private struct ErrorEntry: Decodable {
    var extensions: ErrorExtensions?
}

private struct ErrorExtensions: Decodable {
    var code: String?
}
