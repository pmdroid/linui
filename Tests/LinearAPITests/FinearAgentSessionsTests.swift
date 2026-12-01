import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The Linear agents tab against a running pmdroid/finear (PAS-3087): an
/// agent app works on an issue delegated to it, and the person watching in
/// LinUI lists the session, reads its timeline and plan, and replies in its
/// thread, all with the person's own token.
///
/// Off unless `LINUI_FINEAR_URL` names finear's GraphQL endpoint, for example
/// `http://127.0.0.1:4471/graphql`. The test installs finear's confidential
/// fixture agent (`30000000-…-0001`) in Workspace 1 and creates its own issue,
/// so it can run against a server other tests use.
///
/// finear turns only its `/__test/agents/prompt` control call into a prompt
/// activity, not a comment in the session thread as Linear does. With
/// `LINUI_FINEAR_CONTROL_TOKEN` set to finear's `CONTROL_TOKEN`, the test
/// also prompts that way and checks the timeline shows it.
@MainActor
@Suite(.enabled(if: finearEndpoint != nil), .serialized)
struct FinearAgentSessionsTests {
    private static let agentClient = (
        id: "30000000-0000-4000-8000-000000000001",
        secret: "finear-fixture-oauth-secret"
    )
    private static let redirect = "http://127.0.0.1:5555/callback"
    private static let primary = (
        organization: "10000000-0000-4000-8000-000000000001",
        user: "10000000-0000-4000-8000-000000000002"
    )
    private static let primaryTeam = "10000000-0000-4000-8000-000000000003"

    private let endpoint: URL
    private let base: URL
    private let human = APIKeyTransport(key: "finear-fixture-primary-key")

    init() throws {
        endpoint = try #require(finearEndpoint)
        base = try #require(URL(string: "/", relativeTo: endpoint)?.absoluteURL)
    }

    @Test func watchAndReplyToAnAgentSession() async throws {
        let agent = try await installAgent()
        let issueID = try await createIssue()
        _ = try await graphQL(human, """
        mutation { issueUpdate(id: "\(issueID)", input: { delegateId: "\(agent.userID)" }) { success } }
        """)
        let sessionID = try await agentSessionID(onIssue: issueID, as: agent.transport)
        try await agentWorks(sessionID, as: agent.transport)

        // What the person sees, with their own token.
        let client = LinearAgentSessionClient(transport: human, endpoint: endpoint)
        let store = LinearAgentSessionsStore(
            fetcher: client,
            replies: LinearCommentClient(transport: human, endpoint: endpoint),
            viewerID: Self.primary.user
        )
        await store.refresh()
        #expect(store.errorMessage == nil)
        let session = try #require(store.sessions.first { $0.id == sessionID })
        #expect(session.status == .awaitingInput)
        #expect(session.isRunning)
        #expect(session.issue?.id == issueID)
        #expect(session.agent.id == agent.userID)
        #expect(session.url != nil)
        #expect(session.pullRequestLinks.map(\.title) == ["PR #48"])
        #expect(session.plan.map(\.status) == [.completed, .inProgress])
        #expect(store.runningCount >= 1)
        #expect(LinearAgentSessionList.runningSession(forIssueID: issueID, in: store.sessions)?
            .id == sessionID)
        let mine = LinearAgentSessionFilter(scope: .mine)
            .apply(to: store.sessions, viewerID: Self.primary.user, issueID: nil)
        #expect(mine.contains { $0.id == sessionID })
        let thisIssue = LinearAgentSessionFilter(scope: .thisIssue)
            .apply(to: store.sessions, viewerID: nil, issueID: issueID)
        #expect(thisIssue.map(\.id) == [sessionID])

        store.select(sessionID)
        await store.refresh()
        let detail = try #require(store.selectedDetail)
        #expect(detail.timeline.map(\.content) == [
            .thought("Checking the keychain item first."),
            .action(action: "Read", parameter: "KeychainItem.swift", result: "Default access list"),
            .elicitation("Login keychain only?"),
        ])

        // The reply box posts a comment in the session thread.
        let threadID = try #require(session.threadCommentID)
        #expect(await store.sendReply("Login keychain only.", to: sessionID))
        #expect(store.replyStatus == .idle)
        let thread = try await graphQL(human, """
        { comment(id: "\(threadID)") { children { nodes { body parent { id } } } } }
        """)
        #expect(thread.contains("Login keychain only."))

        guard let control = ProcessInfo.processInfo.environment["LINUI_FINEAR_CONTROL_TOKEN"] else {
            return
        }
        try await prompt(sessionID, body: "Keep the existing service name.", control: control)
        await store.refresh()
        #expect(store.selectedDetail?.timeline.last?.content == .prompt("Keep the existing service name."))
        #expect(store.selectedDetail?.timeline.last?.author?.id == Self.primary.user)
    }

    // MARK: Agent side

    private struct Agent {
        var userID: String
        var transport: BearerTransport
    }

    /// Installs finear's fixture agent app in Workspace 1 (`actor=app`).
    private func installAgent() async throws -> Agent {
        let http = URLSessionTransport(session: AgentNoRedirects.session())
        var authorize = URLComponents(
            url: base.appending(path: "oauth/authorize"),
            resolvingAgainstBaseURL: false
        )
        authorize?.queryItems = [
            URLQueryItem(name: "client_id", value: Self.agentClient.id),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "read,write,app:assignable,app:mentionable"),
            URLQueryItem(name: "actor", value: "app"),
            URLQueryItem(name: "state", value: "agent"),
        ]
        let (page, _) = try await http.send(URLRequest(url: #require(authorize?.url)))
        let html = try #require(String(bytes: page, encoding: .utf8))
        let nonce = try #require(html.firstMatch(of: /name="consent" value="([^"]+)"/)?.1)
        let approval = try await http.send(form(base.appending(path: "oauth/authorize"), [
            "consent": String(nonce), "decision": "allow", "user_id": Self.primary.user,
            "workspace_id": Self.primary.organization, "team_id": Self.primaryTeam,
        ]))
        let location = try #require(approval.1.value(forHTTPHeaderField: "Location"))
        let code = try #require(URLComponents(string: location)?.queryItems?.first { $0.name == "code" }?
            .value)
        let (tokens, _) = try await http.send(form(base.appending(path: "oauth/token"), [
            "grant_type": "authorization_code", "client_id": Self.agentClient.id,
            "client_secret": Self.agentClient.secret, "redirect_uri": Self.redirect, "code": code,
        ]))
        let token = try #require(
            (JSONSerialization.jsonObject(with: tokens) as? [String: Any])?["access_token"] as? String
        )
        let transport = BearerTransport(token: token)
        let viewer = try await graphQL(transport, "{ viewer { id } }")
        let userID = try #require(viewer.firstMatch(of: /"id":"([^"]+)"/)?.1)
        return Agent(userID: String(userID), transport: transport)
    }

    private func agentSessionID(onIssue issueID: String, as agent: BearerTransport) async throws -> String {
        for _ in 0 ..< 20 {
            let detail = try await LinearAgentSessionClient(transport: agent, endpoint: endpoint)
                .fetchSessions(limit: 50)
            if let session = detail.first(where: { $0.issue?.id == issueID }) {
                return session.id
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw AgentSessionMissing()
    }

    private func agentWorks(_ sessionID: String, as agent: BearerTransport) async throws {
        let activities = [
            #"{ type: "thought", body: "Checking the keychain item first." }"#,
            #"{ type: "action", action: "Read", parameter: "KeychainItem.swift", result: "Default access list" }"#,
        ]
        for content in activities {
            _ = try await graphQL(agent, """
            mutation { agentActivityCreate(input: { agentSessionId: "\(sessionID)", content: \(content) }) { success } }
            """)
        }
        _ = try await graphQL(agent, """
        mutation { agentSessionUpdate(id: "\(sessionID)", input: {
          plan: [{ content: "Reproduce", status: "completed" }, { content: "Fix the ACL", status: "inProgress" }],
          addedExternalUrls: [{ label: "Pull request", url: "https://github.com/pmdroid/linui/pull/48" }]
        }) { success } }
        """)
        _ = try await graphQL(agent, """
        mutation { agentActivityCreate(input: { agentSessionId: "\(sessionID)",
          content: { type: "elicitation", body: "Login keychain only?" } }) { success } }
        """)
    }

    // MARK: Helpers

    private func createIssue() async throws -> String {
        let created = try await graphQL(human, """
        mutation { issueCreate(input: { teamId: "\(Self.primaryTeam)", title: "Agent overlay \(UUID().uuidString)" }) {
          issue { id } } }
        """)
        return try String(#require(created.firstMatch(of: /"id":"([^"]+)"/)?.1))
    }

    private func prompt(_ sessionID: String, body: String, control: String) async throws {
        var request = URLRequest(url: base.appending(path: "__test/agents/prompt"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(control)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["sessionId": sessionID, "body": body])
        let (_, response) = try await URLSessionTransport().send(request)
        #expect(response.statusCode == 200)
    }

    /// Sends `query` and returns the body; fails the test on GraphQL errors.
    @discardableResult
    private func graphQL(_ transport: some HTTPTransport, _ query: String) async throws -> String {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query])
        let (data, response) = try await transport.send(request)
        let body = String(bytes: data, encoding: .utf8) ?? ""
        #expect(response.statusCode == 200, "\(body)")
        #expect(!body.contains("\"errors\""), "\(body)")
        return body
    }

    private func form(_ url: URL, _ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        let encoded = (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        request.httpBody = Data(encoded.utf8)
        return request
    }
}

private struct AgentSessionMissing: Error {}

/// Sends an OAuth access token, as the agent app does.
private struct BearerTransport: HTTPTransport {
    var token: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await URLSessionTransport().send(request)
    }
}

/// Reads the consent page's 302 instead of following it to the loopback
/// callback, where nothing listens.
private final class AgentNoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: AgentNoRedirects(), delegateQueue: nil)
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
