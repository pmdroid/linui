import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Assigns an issue with Linear's `issueUpdate` mutation. LinUI calls it only
/// when the user confirms a triage suggestion's "Assign to me".
///
/// Pass an `AuthorizedTransport` so requests carry the bearer token.
public struct LinearIssueAssigner: IssueAssigning {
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

    public static let assignMutation = """
    mutation LinUIAssignIssue($id: String!, $assigneeId: String!) {
      issueUpdate(id: $id, input: { assigneeId: $assigneeId }) {
        success
      }
    }
    """

    public func assign(issueID: String, toUserID userID: String) async throws {
        let request = try makeRequest(issueID: issueID, userID: userID)
        let (data, response) = try await transport.send(request)
        let headers = LinearInboxClient.headers(of: response)

        if response.statusCode == 429 || LinearInboxClient.isRateLimited(data) {
            throw RateLimitedError(
                retryAfter: RateLimitHeaders.retryAfter(from: headers, now: now()),
                snapshot: RateLimitHeaders.snapshot(from: headers)
            )
        }
        let envelope = try? JSONDecoder().decode(AssignEnvelope.self, from: data)
        let serverMessage = envelope?.errors?.first.map(\.message).flatMap { $0.isEmpty ? nil : $0 }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw LinearHTTPError(
                statusCode: response.statusCode,
                message: serverMessage ?? "Linear answered HTTP \(response.statusCode)."
            )
        }
        guard envelope?.data?.issueUpdate?.success == true else {
            throw LinearDecodingError(message: serverMessage ?? "Linear did not assign the issue.")
        }
    }

    func makeRequest(issueID: String, userID: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let operation = LinearGraphQLOperation(
            operationName: "LinUIAssignIssue",
            query: Self.assignMutation,
            variables: ["id": issueID, "assigneeId": userID]
        )
        request.httpBody = try JSONEncoder().encode(operation)
        return request
    }
}

private struct AssignEnvelope: Decodable {
    var data: AssignData?
    var errors: [AssignError]?
}

private struct AssignData: Decodable {
    var issueUpdate: AssignPayload?
}

private struct AssignPayload: Decodable {
    var success: Bool
}

private struct AssignError: Decodable {
    var message: String
}
