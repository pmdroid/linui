import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The Linear agents tab's reads (PAS-3087). The fixtures were recorded from
/// pmdroid/finear with `LinearAgentSessionQuery`'s documents: Fixture Agent
/// delegated on ENG-1 posted a thought, an action, an ephemeral action, a
/// plan, a pull request link and a question, and Human 1 answered.
struct LinearAgentSessionClientTests {
    @Test func listsSessionsFromBothPagesNewestFirst() async throws {
        let http = FakeHTTP { _ in try (
            200,
            String(bytes: fixture("agent-sessions-finear.json"), encoding: .utf8) ?? ""
        ) }
        let client = LinearAgentSessionClient(transport: http)

        let sessions = try await client.fetchSessions(limit: 50)

        let session = try #require(sessions.first)
        #expect(sessions.count == 1)
        #expect(session.id == "bc0368f8-5173-414b-b5c8-782924881fa2")
        #expect(session.agent.displayName == "Fixture Agent")
        #expect(session.creator?.id == "10000000-0000-4000-8000-000000000002")
        #expect(session.issue?.identifier == "ENG-1")
        #expect(session.issue?.title == "Review the login pull request")
        #expect(session.threadCommentID == "6ab9f219-11a1-4bad-a0ac-850a653de202")
        #expect(session.url?
            .absoluteString == "https://linear.app/agent-session/bc0368f8-5173-414b-b5c8-782924881fa2")
        #expect(session.pullRequestLinks.map(\.title) == ["PR #48"])
        // finear sends the plan JSON scalar as a string.
        #expect(session.plan == [
            LinearAgentPlanStep(content: "Reproduce the prompt", status: .completed),
            LinearAgentPlanStep(content: "Align the ACL", status: .inProgress),
        ])

        let request = try #require(http.requests.current.first)
        let body = try #require(request.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        #expect(body.contains("LinUIAgentSessions"))
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test func readsASessionTimelineOldestFirst() async throws {
        let http = FakeHTTP { _ in try (
            200,
            String(bytes: fixture("agent-session-finear.json"), encoding: .utf8) ?? ""
        ) }
        let client = LinearAgentSessionClient(transport: http)

        let detail = try await client.fetchSession(id: "bc0368f8-5173-414b-b5c8-782924881fa2")

        // head and tail overlap; each activity is kept once.
        #expect(detail.activities.count == 5)
        #expect(detail.activities.map(\.content) == [
            .thought("Reading the keychain code first."),
            .action(
                action: "Read",
                parameter: "KeychainItem.swift",
                result: "Created with default access list"
            ),
            .action(action: "Searching", parameter: "SecAccessCreate", result: nil),
            .elicitation("Login keychain only, or also the data-protection keychain?"),
            .prompt("Login keychain only, please."),
        ])
        #expect(detail.activities[2].ephemeral)
        // People are named by display name, agents by app name.
        #expect(detail.activities.last?.author?.displayName == "Human 1")
        #expect(detail.activities.first?.author?.displayName == "Fixture Agent")
        // The replaced ephemeral action is not drawn.
        #expect(detail.timeline.count == 4)
        #expect(detail.session.status == .pending)

        let body = try #require(http.requests.current.first?.httpBody)
        let sent = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect((sent?["variables"] as? [String: String])?["id"] == "bc0368f8-5173-414b-b5c8-782924881fa2")
    }

    @Test func readsThreadRepliesAndMatchesSourceComments() throws {
        let data = try fixture("agent-session-finear.json")
        let fixtureText = try #require(String(data: data, encoding: .utf8))
        let thread = """
        "thread": {"children":{"nodes":[]},"parent":{"children":{"nodes":[
          {"id":"reply","body":"Login keychain only, please.","createdAt":"2026-12-01T10:00:00Z"},
          {"id":"next","body":"One more thing.","createdAt":"2026-12-01T10:00:01Z"}
        ]}}},
        """
        let enriched = fixtureText
            .replacingOccurrences(of: "\"head\":", with: thread + "\"head\":")
        var envelope = try #require(JSONSerialization.jsonObject(with: Data(enriched.utf8)) as? [String: Any])
        var payload = try #require(envelope["data"] as? [String: Any])
        var session = try #require(payload["agentSession"] as? [String: Any])
        for pageKey in ["head", "tail"] {
            var page = try #require(session[pageKey] as? [String: Any])
            var nodes = try #require(page["nodes"] as? [[String: Any]])
            for index in nodes.indices {
                let content = nodes[index]["content"] as? [String: Any]
                if content?["__typename"] as? String == "AgentActivityPromptContent" {
                    nodes[index]["sourceComment"] = ["id": "reply"]
                }
            }
            page["nodes"] = nodes
            session[pageKey] = page
        }
        payload["agentSession"] = session
        envelope["data"] = payload
        let detail = try LinearAgentSessionDecoder
            .session(from: JSONSerialization.data(withJSONObject: envelope))
        #expect(detail.threadMessages.map(\.id) == ["reply", "next"])
        #expect(detail.activities.last?.sourceCommentID == "reply")
        let rows = LinearAgentChat.rows(detail: detail)
        #expect(rows.filter { $0.side == .user }.count == 2)
    }

    @Test func mergesHeadAndTailWhicheverWayLinearOrders() throws {
        func node(_ id: String, _ updated: String) -> String {
            """
            {"id":"\(id)","status":"active","url":null,"summary":null,"plan":null,
             "createdAt":"2026-12-01T10:00:00.000Z","updatedAt":"\(updated)","startedAt":null,
             "endedAt":null,"dismissedAt":null,"appUser":{"id":"paws","name":"Paws","displayName":"paws",
             "avatarUrl":null},"creator":null,"issue":null,"comment":null,"externalLinks":[]}
            """
        }
        // Oldest first: the newest rows are only on the tail page.
        let body = """
        {"data":{"head":{"nodes":[\(node("old", "2026-12-01T10:00:00.000Z"))]},
                 "tail":{"nodes":[\(node("new", "2026-12-01T12:00:00.000Z")),\(node("mid", "2026-12-01T11:00:00.000Z"))]}}}
        """
        let sessions = try LinearAgentSessionDecoder.sessions(from: Data(body.utf8), limit: 2)
        #expect(sessions.map(\.id) == ["new", "mid"])
        #expect(sessions.first?.agent.displayName == "Paws")
    }

    @Test func readsPlansSentAsJSONObjectsAndUnknownStatuses() throws {
        let body = """
        {"data":{"head":{"nodes":[{"id":"s","status":"somethingNew","url":null,"summary":"",
          "plan":{"entries":[{"content":"Write tests","status":"completed"},{"content":"  ","status":"pending"},
                             {"content":"Ship","status":"later"}],"updatedAt":"2026-12-01T10:00:00Z"},
          "createdAt":"2026-12-01T10:00:00Z","updatedAt":"2026-12-01T10:00:00Z","startedAt":null,
          "endedAt":null,"dismissedAt":null,"appUser":null,"creator":null,"issue":null,
          "comment":{"id":"reply","parent":{"id":"root"}},"externalLinks":[]}]},"tail":{"nodes":[]}}}
        """
        let session = try #require(LinearAgentSessionDecoder.sessions(from: Data(body.utf8), limit: 5).first)
        #expect(session.plan == [
            LinearAgentPlanStep(content: "Write tests", status: .completed),
            LinearAgentPlanStep(content: "Ship", status: .pending),
        ])
        // An unknown status is shown, never counted as running.
        #expect(session.status == .stale)
        #expect(session.summary == nil)
        // Replies go to the thread's top-level comment.
        #expect(session.threadCommentID == "root")
    }

    @Test func rateLimitAndGraphQLErrorsSurface() async throws {
        let limited = LinearAgentSessionClient(transport: FakeHTTP { _ in
            (400, #"{"errors":[{"message":"Rate limited","extensions":{"code":"RATELIMITED"}}]}"#)
        })
        await #expect(throws: RateLimitedError.self) {
            try await limited.fetchSessions(limit: 10)
        }
        let missing = LinearAgentSessionClient(transport: FakeHTTP { _ in
            (200, #"{"data":{"agentSession":null},"errors":[{"message":"Agent session not found"}]}"#)
        })
        await #expect(throws: LinearDecodingError(message: "Agent session not found")) {
            try await missing.fetchSession(id: "nope")
        }
        let denied = LinearAgentSessionClient(transport: FakeHTTP { _ in
            (403, #"{"errors":[{"message":"Forbidden"}]}"#)
        })
        await #expect(throws: LinearHTTPError(statusCode: 403, message: "Forbidden")) {
            try await denied.fetchSessions(limit: 10)
        }
    }

    @Test func documentsStayWellUnderLinearsComplexityLimit() {
        #expect(GraphQLComplexity.estimate(LinearAgentSessionQuery.sessionsDocument) < GraphQLComplexity
            .limit / 4)
        #expect(GraphQLComplexity.estimate(LinearAgentSessionQuery.sessionDocument) < GraphQLComplexity
            .limit / 4)
    }

    /// Reads only: the tab never sends a mutation, and replies go through
    /// `commentCreate` (`LinearCommentClient`), so `read,write` covers it.
    @Test func documentsAreQueriesOnly() {
        for document in [LinearAgentSessionQuery.sessionsDocument, LinearAgentSessionQuery.sessionDocument] {
            #expect(document.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("query "))
            #expect(!document.contains("mutation"))
        }
    }
}
