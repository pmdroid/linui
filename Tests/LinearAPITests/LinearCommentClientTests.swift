import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct LinearCommentClientTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let reply = NewComment(
        id: "4f6d1d8e-9c1b-4f5e-8a8e-2b7c4b8f9a10",
        issueID: "issue-1",
        parentID: "c-parent",
        body: "Agreed. **Vector clocks** it is.\n\n- [ ] migrate"
    )

    @Test func sendsCommentCreateWithTheThreadParentAndDecodesTheStoredReply() async throws {
        let transport = CommentTransport(status: 200, body: Self.storedReply)
        let stored = try await makeClient(transport).createComment(reply)

        #expect(stored.id == reply.id)
        #expect(stored.parentID == "c-parent")
        #expect(stored.body == reply.body)
        #expect(stored.author.displayName == "Pascal M.")
        #expect(stored.url?.absoluteString == "https://linear.app/northwind/issue/ARC-482#comment-4f6d1d8e")
        #expect(stored.createdAt.timeIntervalSince1970 == 1_796_061_600)

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url == LinearEndpoint.graphql)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let json = try body(of: request)
        let query = try #require(json["query"] as? String)
        #expect(query.contains("commentCreate(input: $input)"))
        #expect(query.contains("parent { id }"))
        let variables = try #require(json["variables"] as? [String: Any])
        let input = try #require(variables["input"] as? [String: String])
        #expect(input == [
            "id": reply.id,
            "issueId": "issue-1",
            "parentId": "c-parent",
            "body": reply.body,
        ])
    }

    @Test func topLevelCommentLeavesParentIdOut() async throws {
        let transport = CommentTransport(status: 200, body: Self.storedReply)
        var topLevel = reply
        topLevel.parentID = nil
        _ = try await makeClient(transport).createComment(topLevel)

        let request = try #require(await transport.requests.first)
        let variables = try #require(try body(of: request)["variables"] as? [String: Any])
        let input = try #require(variables["input"] as? [String: String])
        #expect(input["parentId"] == nil)
        #expect(input.keys.sorted() == ["body", "id", "issueId"])
    }

    @Test func graphQLErrorIsReported() async throws {
        let body = Data(#"""
        {"data":null,"errors":[{"message":"Comment parent must belong to same issue",
        "extensions":{"code":"INVALID_INPUT"}}]}
        """#.utf8)
        let error = await #expect(throws: LinearDecodingError.self) {
            try await makeClient(CommentTransport(status: 200, body: body)).createComment(reply)
        }
        #expect(error?.message == "Comment parent must belong to same issue")
    }

    @Test func unsuccessfulPayloadIsAnError() async throws {
        let body = Data(#"{"data":{"commentCreate":{"success":false,"comment":null}}}"#.utf8)
        let error = await #expect(throws: LinearDecodingError.self) {
            try await makeClient(CommentTransport(status: 200, body: body)).createComment(reply)
        }
        #expect(error?.message == "Linear did not create the comment.")
    }

    @Test func httpErrorsKeepStatusAndMessage() async throws {
        let body = Data(#"{"errors":[{"message":"Invalid scope: comments:create required"}]}"#.utf8)
        let error = await #expect(throws: LinearHTTPError.self) {
            try await makeClient(CommentTransport(status: 403, body: body)).createComment(reply)
        }
        #expect(error == LinearHTTPError(statusCode: 403, message: "Invalid scope: comments:create required"))

        let gateway = await #expect(throws: LinearHTTPError.self) {
            try await makeClient(CommentTransport(status: 502, body: Data("<html>".utf8)))
                .createComment(reply)
        }
        #expect(gateway?.message == "Linear answered HTTP 502.")
    }

    @Test func rateLimitIsReportedWithRetryAfter() async throws {
        let transport = CommentTransport(
            status: 429,
            body: Data(#"{"errors":[{"message":"Rate limit exceeded"}]}"#.utf8),
            headers: ["Retry-After": "30"]
        )
        let error = await #expect(throws: RateLimitedError.self) {
            try await makeClient(transport).createComment(reply)
        }
        #expect(error?.retryAfter == 30)
    }

    @MainActor
    @Test func failedSendThroughTheComposerKeepsTheDraft() async {
        let transport = CommentTransport(
            status: 500,
            body: Data(#"{"errors":[{"message":"Internal error"}]}"#.utf8)
        )
        let composer = ReplyComposer(creator: makeClient(transport))
        let target = ReplyTarget(issueID: "issue-1", parentID: "c-parent")
        composer.setDraft("Still here?", for: target)

        #expect(await composer.send(target) == false)
        #expect(composer.draft(for: target) == "Still here?")
        #expect(composer.error(for: target) == "Reply not sent: Internal error")
        #expect(composer.comments(forIssue: "issue-1", loaded: []).isEmpty)
    }

    private func makeClient(_ transport: CommentTransport) -> LinearCommentClient {
        let now = now
        return LinearCommentClient(transport: transport, now: { now })
    }

    private func body(of request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static let storedReply = Data(#"""
    {
      "data": {
        "commentCreate": {
          "success": true,
          "comment": {
            "id": "4f6d1d8e-9c1b-4f5e-8a8e-2b7c4b8f9a10",
            "body": "Agreed. **Vector clocks** it is.\n\n- [ ] migrate",
            "createdAt": "2026-11-30T18:00:00.000Z",
            "url": "https://linear.app/northwind/issue/ARC-482#comment-4f6d1d8e",
            "parent": { "id": "c-parent" },
            "user": { "id": "u-pascal", "displayName": "Pascal M.", "avatarUrl": null }
          }
        }
      }
    }
    """#.utf8)
}

private actor CommentTransport: HTTPTransport {
    private let status: Int
    private let body: Data
    private let headers: [String: String]
    private(set) var requests: [URLRequest] = []

    init(status: Int, body: Data, headers: [String: String] = [:]) {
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
