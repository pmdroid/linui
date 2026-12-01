import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Posts replies with Linear's `commentCreate` mutation.
///
/// The body is Markdown and is sent as typed. `parentId` must be the thread's
/// top-level comment on the same issue; that is what makes the reply show up
/// nested in Linear's web app. The client sends its own UUID as `id`, so the
/// optimistic row and the stored comment have the same ID.
///
/// Pass an `AuthorizedTransport` so requests carry the bearer token.
public struct LinearCommentClient: CommentCreating {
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

    /// The returned fields match `IssueDetailDecoder`'s comment fields.
    public static let commentCreateMutation = """
    mutation LinUICommentCreate($input: CommentCreateInput!) {
      commentCreate(input: $input) {
        success
        comment {
          id
          body
          createdAt
          url
          parent { id }
          user { id displayName avatarUrl }
        }
      }
    }
    """

    public func createComment(_ comment: NewComment) async throws -> IssueComment {
        let request = try makeRequest(comment)
        let (data, response) = try await transport.send(request)
        let headers = LinearInboxClient.headers(of: response)

        if response.statusCode == 429 || LinearInboxClient.isRateLimited(data) {
            throw RateLimitedError(
                retryAfter: RateLimitHeaders.retryAfter(from: headers, now: now()),
                snapshot: RateLimitHeaders.snapshot(from: headers)
            )
        }
        let envelope = try? LinearJSON.makeDecoder().decode(CommentCreateEnvelope.self, from: data)
        let ok = (200 ..< 300).contains(response.statusCode)
        let serverMessage = envelope?.errors?.first.map(\.message).flatMap { $0.isEmpty ? nil : $0 }

        if !ok {
            throw LinearHTTPError(
                statusCode: response.statusCode,
                message: serverMessage ?? "Linear answered HTTP \(response.statusCode)."
            )
        }
        guard let envelope else {
            throw LinearDecodingError(message: "Could not decode the commentCreate response.")
        }
        guard let payload = envelope.data?.commentCreate else {
            throw LinearDecodingError(message: serverMessage ?? "Response did not include commentCreate.")
        }
        guard payload.success, let stored = payload.comment else {
            throw LinearDecodingError(message: serverMessage ?? "Linear did not create the comment.")
        }
        return IssueComment(node: stored)
    }

    func makeRequest(_ comment: NewComment) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let input = CommentCreateInput(
            id: comment.id,
            issueId: comment.issueID,
            parentId: comment.parentID,
            body: comment.body
        )
        let body = CommentCreateRequest(
            query: Self.commentCreateMutation,
            variables: CommentCreateVariables(input: input)
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }
}

private struct CommentCreateRequest: Encodable {
    var query: String
    var variables: CommentCreateVariables
}

private struct CommentCreateVariables: Encodable {
    var input: CommentCreateInput
}

/// `parentId` is left out of the JSON when nil (a top-level comment).
private struct CommentCreateInput: Encodable {
    var id: String
    var issueId: String
    var parentId: String?
    var body: String
}

private struct CommentCreateEnvelope: Decodable {
    var data: CommentCreateData?
    var errors: [CommentCreateError]?
}

private struct CommentCreateData: Decodable {
    var commentCreate: CommentCreatePayload?
}

private struct CommentCreatePayload: Decodable {
    var success: Bool
    var comment: WireIssueComment?
}

private struct CommentCreateError: Decodable {
    var message: String
}
