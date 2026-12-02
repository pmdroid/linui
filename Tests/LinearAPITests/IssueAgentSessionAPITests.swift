import Foundation
@testable import LinearAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct IssueAgentSessionAPITests {
    @Test(arguments: [false, true])
    func visitsOnlyFourPagesFromTheNewestEnd(backward: Bool) async throws {
        let http = FakeHTTP { request in
            let body = try #require(request.httpBody)
            let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let query = try #require(json["query"] as? String)
            let variables = try #require(json["variables"] as? [String: String])
            guard let cursor = variables["cursor"] else {
                let latest = Self.connection(offset: 0, backward: backward)
                let oldest = Self.connection(offset: 500, backward: backward)
                return (200, """
                {"data":{"head":\(backward ? oldest : latest),"tail":\(backward ? latest : oldest)}}
                """)
            }
            #expect(query.contains(backward ? "before: $cursor" : "after: $cursor"))
            let offset = try #require(Int(cursor))
            return (200, """
            {"data":{"head":\(Self.connection(offset: offset, backward: backward))}}
            """)
        }
        let client = LinearAgentSessionClient(transport: http)
        let history = try await client.fetchSessionHistory()
        #expect(http.requests.current.count == 4)
        #expect(history.count == 200)
        #expect(history.first?.id == "session-0")
        #expect(history.last?.id == "session-199")
        #expect(history.filter { $0.issue?.id == "target" }.map(\.id) == ["session-71"])
    }

    @Test func removalUsesAnExplicitNullDelegateAndReportsRejections() async throws {
        let http = FakeHTTP { request in
            let body = try #require(request.httpBody)
            let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let query = try #require(json["query"] as? String)
            #expect(query.contains("issueUpdate(id: $id, input: { delegateId: null })"))
            #expect((json["variables"] as? [String: String])?["id"] == "issue")
            return (200, #"{"data":{"issueUpdate":{"success":true}}}"#)
        }
        try await LinearAgentSessionClient(transport: http).removeDelegate(issueID: "issue")

        let denied = LinearAgentSessionClient(transport: FakeHTTP { _ in
            (200, #"{"errors":[{"message":"Forbidden"}],"data":{"issueUpdate":null}}"#)
        })
        await #expect(throws: LinearDecodingError(message: "Forbidden")) {
            try await denied.removeDelegate(issueID: "issue")
        }
    }

    @Test func issueQueryReadsDelegateIdentity() throws {
        #expect(IssueDetailQuery.issueDocument.contains("delegate { id name displayName avatarUrl }"))
        let payload = Data(#"""
        {"data":{"issue":{"id":"issue","identifier":"PAS-1","title":"Test","url":"https://linear.app/x/issue/PAS-1",
          "delegate":{"id":"paws","name":"Paws","displayName":"paws-app","avatarUrl":"https://example.com/paws.png"}}}}
        """#.utf8)
        let detail = try IssueDetailDecoder.decode(payload)
        #expect(detail.delegate?.id == "paws")
        #expect(detail.delegate?.displayName == "Paws")
        #expect(detail.delegate?.avatarURL?.host == "example.com")
    }

    private static func connection(offset: Int, backward: Bool) -> String {
        let nodes = (offset ..< offset + 50).map { index in
            let date = Date(timeIntervalSince1970: 1_800_000_000 - Double(index)).ISO8601Format()
            let issueID = index == 71 ? "target" : "other"
            return """
            {"id":"session-\(index)","status":"complete","createdAt":"\(date)","updatedAt":"\(date)",
             "issue":{"id":"\(issueID)","identifier":"PAS-1","title":"Issue"}}
            """
        }
        let next = offset + 50
        return """
        {"nodes":[\(nodes.joined(separator: ","))],
         "pageInfo":{"hasNextPage":\(!backward),"hasPreviousPage":\(backward),
                     "startCursor":"\(backward ? next : offset)","endCursor":"\(backward ? offset : next)"}}
        """
    }
}
