import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct LinearIssueAssignerTests {
    @Test func sendsIssueUpdateWithTheAssignee() async throws {
        let http = FakeHTTP { _ in (200, #"{"data":{"issueUpdate":{"success":true}}}"#) }
        try await LinearIssueAssigner(transport: http).assign(issueID: "issue-1", toUserID: "user-9")

        let request = try #require(http.requests.current.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url == LinearEndpoint.graphql)
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try #require(json["query"] as? String)
        #expect(query.contains("issueUpdate(id: $id, input: { assigneeId: $assigneeId })"))
        #expect(json["variables"] as? [String: String] == ["id": "issue-1", "assigneeId": "user-9"])
    }

    @Test func aRefusedUpdateThrowsLinearsMessage() async {
        let http = FakeHTTP { _ in
            (200, #"{"data":null,"errors":[{"message":"Entity not found: Issue"}]}"#)
        }
        await #expect(throws: LinearDecodingError(message: "Entity not found: Issue")) {
            try await LinearIssueAssigner(transport: http).assign(issueID: "gone", toUserID: "user-9")
        }
    }

    @Test func rateLimitsThrowRateLimitedError() async {
        let http = FakeHTTP { _ in (429, #"{"errors":[{"message":"Rate limited"}]}"#) }
        await #expect(throws: RateLimitedError.self) {
            try await LinearIssueAssigner(transport: http).assign(issueID: "issue-1", toUserID: "user-9")
        }
    }
}
