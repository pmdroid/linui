import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct AgentSessionInboxTests {
    @Test(arguments: [
        "agentSessionCreated", "agentSessionActivity", "agentSessionElicitation", "agentSessionAwaitingInput",
    ])
    func nativeNotificationsResolveTheirIssue(type: String) async throws {
        let transport = FakeHTTP { request in
            let body = try #require(request.httpBody)
            let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let query = try #require(json["query"] as? String)
            if query.contains("query LinUIInboxAgentSessions") {
                #expect((json["variables"] as? [String: String])?["session0"] == "target")
                return (200, #"""
                {"data":{"session0":{"issue":{"id":"issue","identifier":"PAS-1","title":"Issue"},
                  "appUser":{"displayName":"Build Agent"}}}}
                """#)
            }

            #expect(query.contains("... on AgentSessionNotification"))
            return (200, """
            {"data":{"inboxNotifications":{"pageInfo":{"hasNextPage":false},"nodes":[
              {"__typename":"AgentSessionNotification","id":"row","type":"\(type)",
               "createdAt":"2026-12-02T00:00:00Z","agentSessionId":"target"}
            ]}}}
            """)
        }
        let result = try await LinearInboxClient(transport: transport).fetchInbox()
        let item = try #require(result.items.first)
        #expect(item.issueID == "issue")
        #expect(item.agentSessionID == "target")
        #expect(item.opensAgentSession)
        #expect(item.eventActorName == "Build Agent")

        let banner = LocalNotificationContent(item: item)
        let link = InboxDeepLink.url(itemID: banner.itemID)
        #expect(InboxDeepLink.target(from: link) == .item(item.id))
    }

    @Test(arguments: ["issueComment", "issueCommentMention"])
    func linkedParentRoutesRepliesAndMentions(type: String) throws {
        let page = try InboxNotificationsDecoder.decode(Data("""
        {"data":{"inboxNotifications":{"pageInfo":{"hasNextPage":false},"nodes":[
          {"__typename":"IssueNotification","id":"row","type":"\(type)","createdAt":"2026-12-02T00:00:00Z",
           "issue":{"id":"issue","identifier":"PAS-1","title":"Issue"},
           "comment":{"id":"reply","body":"Build finished","parent":{"id":"root","body":"Previous text",
             "agentSession":{"id":"target","appUser":{"displayName":"Build Agent"}}}}}
        ]}}}
        """.utf8))
        let item = try #require(page.items.first)
        #expect(item.agentSessionID == "target")
        #expect(item.opensAgentSession)
        #expect(item.quotedParentComment == nil)
        #expect(item.snippet == "Build finished")
        #expect(item.eventActorName == "Build Agent")
    }
}
