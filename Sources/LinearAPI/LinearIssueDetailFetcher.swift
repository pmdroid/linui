import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Loads an issue with `IssueDetailQuery`, then pages through comments past
/// the first 100 so a notified comment deep in a long thread is still found.
///
/// Pass an `AuthorizedTransport` so requests carry the bearer token. Errors
/// follow the other Linear clients: HTTP 429 or a `RATELIMITED` GraphQL
/// error throws `RateLimitedError`, any other non-2xx throws `LinearHTTPError`
/// with Linear's message (for example a complexity limit), and a 2xx body
/// that cannot be read throws `LinearDecodingError`.
public struct LinearIssueDetailFetcher: IssueDetailFetching {
    private let transport: any HTTPTransport
    private let endpoint: URL
    private let now: @Sendable () -> Date
    /// Upper bound on comment requests per issue, including the first page.
    public let maximumCommentPages: Int

    public init(
        transport: any HTTPTransport,
        endpoint: URL = LinearEndpoint.graphql,
        maximumCommentPages: Int = 20,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.endpoint = endpoint
        self.maximumCommentPages = max(1, maximumCommentPages)
        self.now = now
    }

    public func fetchIssue(id: String) async throws -> IssueDetail {
        let first = try await IssueDetailDecoder.decodeResponse(execute(IssueDetailQuery.issue(id: id)))
        var detail = first.detail
        var pageInfo = first.comments
        var seen = Set(detail.comments.map(\.id))
        var pages = 1
        while pageInfo.hasNextPage, let cursor = pageInfo.endCursor, pages < maximumCommentPages {
            try Task.checkCancellation()
            let page = try await IssueCommentsPageDecoder.decode(
                execute(IssueDetailQuery.comments(issueID: detail.id, after: cursor))
            )
            for comment in page.comments where seen.insert(comment.id).inserted {
                detail.comments.append(comment)
            }
            if page.pageInfo.endCursor == cursor {
                break
            }
            pageInfo = page.pageInfo
            pages += 1
        }
        return detail
    }

    /// Sends one operation and returns the body of a 2xx answer.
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

enum GraphQLErrorBody {
    static func firstMessage(in data: Data) -> String? {
        let message = (try? JSONDecoder().decode(ErrorMessages.self, from: data))?.errors?.first?.message
        return message?.isEmpty == false ? message : nil
    }
}

private struct ErrorMessages: Decodable {
    var errors: [ErrorMessage]?
}

private struct ErrorMessage: Decodable {
    var message: String
}
