import Foundation
@testable import LinearAPI
import LinUICore
import Testing

struct LinearAgentSessionOverviewTests {
    @Test func traversesAllPagesAndDecodesProjectAndLatestActivity() async throws {
        let http = FakeHTTP { request in
            let data = try #require(request.httpBody)
            let operation = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let cursor = (operation?["variables"] as? [String: String])?["cursor"]
            let page = cursor.flatMap(Int.init) ?? 0
            let next = page + 1
            let more = page < 4
            let nodes = (0 ..< 50).map { offset in
                Self.node(id: "session-\(page)-\(offset)")
            }.joined(separator: ",")
            return (200, """
            {"data":{"head":{"nodes":[\(nodes)],"pageInfo":{
                "startCursor":"\(page)", "endCursor":"\(next)", "hasPreviousPage":false, "hasNextPage":\(more)
            }}}}
            """)
        }
        let client = LinearAgentSessionClient(transport: http)
        let sessions = try await client.fetchOverviewSessions(includeHistory: true)

        #expect(sessions.count == 250)
        #expect(http.requests.current.count == 5)
        let first = try #require(sessions.first)
        #expect(first.issue?.project == LinearAgentSessionProject(
            id: "atlas",
            name: "Atlas Sync",
            color: "#5E6AD2"
        ))
        #expect(first.latestActivity == "Which branch should I use?")
        let data = try #require(http.requests.current.last?.httpBody)
        let operation = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let document = try #require(operation?["query"] as? String)
        #expect(document.contains("project { id name color }"))
        #expect(document.contains("activityHead: activities(first: 1"))
    }

    private static func node(id: String) -> String {
        """
        {
          "id":"\(id)", "status":"awaitingInput",
          "createdAt":"2026-12-01T10:00:00Z", "updatedAt":"2026-12-01T12:00:00Z",
          "issue":{"id":"issue","identifier":"ARC-42","title":"Sync","project":{
            "id":"atlas","name":"Atlas Sync","color":"#5E6AD2"
          }},
          "activityHead":{"nodes":[{
            "id":"thought","createdAt":"2026-12-01T11:00:00Z",
            "content":{"__typename":"AgentActivityThoughtContent","body":"Reading about deployment."}
          }]},
          "activityTail":{"nodes":[{
            "id":"question","createdAt":"2026-12-01T12:00:00Z",
            "content":{"__typename":"AgentActivityElicitationContent","body":"Which branch should I use?"}
          }]}
        }
        """
    }
}
