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

/// Fetches the whole of `inboxNotifications` for `PollScheduler`.
///
/// One poll requests `first: 50` and follows `endCursor` until
/// `hasNextPage` is false, so rows past the first 50 reach the sidebar.
/// Pass an `AuthorizedTransport` so requests carry the bearer token. The
/// newest page's rate-limit headers come back with the result.
/// HTTP 429, or a GraphQL error with code `RATELIMITED` (Linear sends those
/// with HTTP 400), throws `RateLimitedError` with the `Retry-After` value.
/// With a `capture`, every response is also handed to it as received; it
/// keeps them only while Settings › Developer is on.
public struct LinearInboxClient: InboxFetching, InboxRawFetching {
    private let transport: any HTTPTransport
    private let endpoint: URL
    private let pageSize: Int
    private let paginator: InboxPaginator
    private let capture: InboxResponseCapture?
    private let now: @Sendable () -> Date

    public init(
        transport: any HTTPTransport,
        endpoint: URL = LinearEndpoint.graphql,
        pageSize: Int = InboxPaginator.pageSize,
        paginator: InboxPaginator = InboxPaginator(),
        capture: InboxResponseCapture? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.endpoint = endpoint
        self.pageSize = pageSize
        self.paginator = paginator
        self.capture = capture
        self.now = now
    }

    /// The operation name in `inboxQuery`.
    public static let inboxOperationName = "LinUIInbox"

    /// Fields match `InboxNotificationsDecoder`. `__typename` picks the
    /// sidebar bucket. `category` is Linear's notification reason (mentions,
    /// reviews, …) and only picks the row icon. Project `color` and `icon`
    /// draw the sidebar marker. The issue comment's `id` and `parent` let the
    /// detail pane reply in its thread. The issue's `team`, its first 10
    /// `labels` and `botActor` feed the local inbox rules. `updatedAt` tells
    /// triage whether a row changed since the agent last looked at it.
    public static let inboxQuery = """
    query LinUIInbox($first: Int!, $after: String) {
      inboxNotifications(first: $first, after: $after) {
        pageInfo { hasNextPage endCursor }
        nodes {
          __typename
          id
          type
          category
          readAt
          snoozedUntilAt
          createdAt
          updatedAt
          actor { id displayName avatarUrl }
          botActor { id name avatarUrl }
          ... on IssueNotification {
            reactionEmoji
            comment { ...LinUIComment parent { ...LinUIComment } }
            parentComment { ...LinUIComment }
            issue {
              id identifier title url priority priorityLabel
              project { ...LinUIProject }
              team { id key name }
              labels(first: 10) { nodes { name color } }
            }
          }
          ... on ProjectNotification {
            reactionEmoji
            comment { ...LinUIComment parent { ...LinUIComment } }
            parentComment { ...LinUIComment }
            project { ...LinUIProject }
            projectUpdate { body url createdAt user { id displayName avatarUrl } }
          }
          ... on AgentSessionNotification {
            agentSessionId
          }
          ... on PullRequestNotification {
            pullRequestId
          }
          ... on DocumentNotification {
            documentId
          }
          ... on InitiativeNotification {
            initiative { id name }
          }
        }
      }
    }

    fragment LinUIProject on Project {
      id
      name
      url
      color
      icon
    }

    fragment LinUIComment on Comment {
      id
      agentSession { id appUser { displayName } }
      body
      url
      createdAt
      user { id displayName avatarUrl }
    }
    """

    public func fetchInbox() async throws -> InboxFetchResult {
        var result = try await paginator.loadAll { cursor in
            try await fetchPage(after: cursor)
        }
        let ids = Set(result.items.filter { $0.issueID == nil }.compactMap(\.agentSessionID))
        let lookup = LinearAgentSessionClient(transport: transport, endpoint: endpoint, now: now)
        let destinations = try await lookup.inboxDestinations(ids: ids.sorted())
        for index in result.items.indices where result.items[index].issueID == nil {
            guard let id = result.items[index].agentSessionID,
                  let destination = destinations[id] else { continue }
            destination.apply(to: &result.items[index])
        }
        return result
    }

    /// Every page of the inbox again, as received, for a debug export.
    /// Sends the same `inboxQuery` a poll sends; nothing goes to `capture`.
    /// A page that doesn't decode ends the walk but is still returned, since
    /// that body is what the export is for. Rate limits still throw.
    public func fetchRawInbox() async throws -> [CapturedInboxResponse] {
        let collected = RawPages()
        _ = try await paginator.loadAll { cursor in
            let raw = try await send(after: cursor, source: .refetch)
            await collected.append(raw)
            do {
                return try page(from: raw)
            } catch is LinearDecodingError {
                return InboxPage(items: [], hasNextPage: false, endCursor: nil)
            } catch is LinearHTTPError {
                return InboxPage(items: [], hasNextPage: false, endCursor: nil)
            }
        }
        return await collected.pages
    }

    /// One page of `inboxNotifications(first:after:)`. `after` is nil for the first page.
    public func fetchPage(after cursor: String?) async throws -> InboxPage {
        let raw = try await send(after: cursor, source: .capture)
        await capture?.record(raw)
        return try page(from: raw)
    }

    private func send(after cursor: String?, source: CapturedInboxResponse.Source) async throws
        -> CapturedInboxResponse
    {
        let request = try makeRequest(after: cursor)
        let (data, response) = try await transport.send(request)
        return CapturedInboxResponse(
            source: source,
            capturedAt: now(),
            operation: Self.inboxOperationName,
            cursor: cursor,
            statusCode: response.statusCode,
            requestHeaders: request.allHTTPHeaderFields ?? [:],
            responseHeaders: Self.headers(of: response),
            body: data
        )
    }

    private func page(from raw: CapturedInboxResponse) throws -> InboxPage {
        let data = raw.body
        let headers = raw.responseHeaders
        let snapshot = RateLimitHeaders.snapshot(from: headers)

        if raw.statusCode == 429 || Self.isRateLimited(data) {
            throw RateLimitedError(
                retryAfter: RateLimitHeaders.retryAfter(from: headers, now: now()),
                snapshot: snapshot
            )
        }
        do {
            var page = try InboxNotificationsDecoder.decode(data)
            page.rateLimit = snapshot
            return page
        } catch let error as LinearDecodingError where !(200 ..< 300).contains(raw.statusCode) {
            throw LinearHTTPError(statusCode: raw.statusCode, message: error.message)
        }
    }

    func makeRequest(after cursor: String? = nil) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = GraphQLRequest(
            query: Self.inboxQuery,
            variables: InboxVariables(first: pageSize, after: cursor)
        )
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

private actor RawPages {
    var pages: [CapturedInboxResponse] = []

    func append(_ page: CapturedInboxResponse) {
        pages.append(page)
    }
}

private struct GraphQLRequest: Encodable {
    var query: String
    var variables: InboxVariables
}

private struct InboxVariables: Encodable {
    var first: Int
    var after: String?

    enum CodingKeys: String, CodingKey {
        case first
        case after
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(first, forKey: .first)
        // An explicit null keeps the first request the same shape as later ones.
        try container.encode(after, forKey: .after)
    }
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
