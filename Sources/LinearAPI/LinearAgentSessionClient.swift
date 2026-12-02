import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Reads the workspace's agent sessions and one session's timeline with the
/// user's OAuth token. `read` scope is enough; replies go through
/// `LinearCommentClient` (`commentCreate`, `write` scope), which LinUI
/// already has. Nothing here writes to Linear.
///
/// Pass an `AuthorizedTransport` so requests carry the bearer token. Errors
/// follow the other Linear clients: HTTP 429 or a `RATELIMITED` GraphQL
/// error throws `RateLimitedError`, any other non-2xx throws
/// `LinearHTTPError`, and a body that can't be read throws
/// `LinearDecodingError`.
public struct LinearAgentSessionClient: LinearAgentSessionFetching {
    private let transport: any HTTPTransport
    private let endpoint: URL
    private let now: @Sendable () -> Date

    public init(
        transport: any HTTPTransport,
        endpoint: URL = LinearEndpoint.graphql,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.endpoint = endpoint
        self.now = now
    }

    public func fetchSessions(limit: Int) async throws -> [LinearAgentSession] {
        try await LinearAgentSessionDecoder.sessions(
            from: execute(LinearAgentSessionQuery.sessions()),
            limit: limit
        )
    }

    public func fetchSessionHistory() async throws -> [LinearAgentSession] {
        let initial = try await LinearAgentSessionDecoder
            .pages(from: execute(LinearAgentSessionQuery.sessions()))
        let latest = initial.head?.sessions.map(\.updatedAt).max() ?? .distantPast
        let backward = (initial.tail?.sessions.map(\.updatedAt).max() ?? .distantPast) > latest
        var page = backward ? initial.tail : initial.head
        var sessions = page?.sessions ?? []
        for _ in 1 ..< 4 {
            guard let info = page?.pageInfo,
                  let cursor = backward
                  ? (info.hasPreviousPage ? info.startCursor : nil)
                  : (info.hasNextPage ? info.endCursor : nil)
            else { break }
            try Task.checkCancellation()
            let operation = LinearAgentSessionQuery.history(cursor: cursor, backward: backward)
            page = try await LinearAgentSessionDecoder.pages(from: execute(operation)).head
            sessions += page?.sessions ?? []
        }
        return LinearAgentSessionList.merged(fresh: sessions, limit: 200)
    }

    public func removeDelegate(issueID: String) async throws {
        let operation = LinearGraphQLOperation(
            operationName: "LinUIRemoveIssueDelegate",
            query: """
            mutation LinUIRemoveIssueDelegate($id: String!) {
              issueUpdate(id: $id, input: { delegateId: null }) { success }
            }
            """,
            variables: ["id": issueID]
        )
        let data = try await execute(operation)
        let result = try JSONDecoder().decode(RemoveDelegateResult.self, from: data)
        guard result.data?.issueUpdate?.success == true else {
            throw LinearDecodingError(message: GraphQLErrorBody
                .firstMessage(in: data) ?? "Could not remove the delegate.")
        }
    }

    public func fetchSession(id: String) async throws -> LinearAgentSessionDetail {
        try await LinearAgentSessionDecoder.session(from: execute(LinearAgentSessionQuery.session(id: id)))
    }

    func execute(_ operation: LinearGraphQLOperation) async throws -> Data {
        let (data, response) = try await transport.send(makeRequest(operation))
        let headers = LinearInboxClient.headers(of: response)
        if response.statusCode == 429 || LinearInboxClient.isRateLimited(data) {
            throw RateLimitedError(
                retryAfter: RateLimitHeaders.retryAfter(from: headers, now: now()),
                snapshot: RateLimitHeaders.snapshot(from: headers)
            )
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw LinearHTTPError(
                statusCode: response.statusCode,
                message: GraphQLErrorBody.firstMessage(in: data)
                    ?? "Linear answered HTTP \(response.statusCode)."
            )
        }
        return data
    }

    func makeRequest(_ operation: LinearGraphQLOperation) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(operation)
        return request
    }
}

private struct RemoveDelegateResult: Decodable {
    struct Payload: Decodable {
        var issueUpdate: Mutation?
    }

    struct Mutation: Decodable {
        var success: Bool
    }

    var data: Payload?
}
