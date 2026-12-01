import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct LinearViewerClientTests {
    private static let viewerBody = """
    {"data":{"viewer":{"id":"user-1","name":"Ada Lovelace","displayName":"ada",\
    "email":"ada@example.com","avatarUrl":"https://example.com/ada.png",\
    "organization":{"id":"org-1","name":"Analytical Engines","urlKey":"engines"}}}}
    """

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func readsTheViewerAndWorkspace() async throws {
        let http = FakeHTTP { _ in (200, Self.viewerBody) }
        let account = try await LinearViewerClient(transport: http).fetchAccount()

        #expect(account == LinearAccount(
            userID: "user-1",
            name: "Ada Lovelace",
            displayName: "ada",
            email: "ada@example.com",
            avatarURL: URL(string: "https://example.com/ada.png"),
            workspaceID: "org-1",
            workspaceName: "Analytical Engines",
            workspaceURLKey: "engines"
        ))
        #expect(account.workspaceURL == URL(string: "https://linear.app/engines"))
        #expect(account.person.displayName == "Ada Lovelace")

        let request = try #require(http.requests.current.first)
        #expect(request.url == LinearEndpoint.graphql)
        #expect(request.httpMethod == "POST")
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try #require(json["query"] as? String)
        #expect(query.contains("viewer {"))
        #expect(query.contains("organization { id name urlKey }"))
    }

    /// Recorded from pmdroid/finear (primary fixture key) with `viewerQuery`.
    /// The sidebar names finear's primary workspace, not the sample one.
    @Test func finearViewerNamesWorkspaceOneInTheSidebar() async throws {
        let body = try #require(String(bytes: fixture("viewer-finear.json"), encoding: .utf8))
        let http = FakeHTTP { _ in (200, body) }
        let account = try await LinearViewerClient(transport: http).fetchAccount()

        #expect(account.workspaceName == "Workspace 1")
        #expect(account.workspaceURLKey == "eng")
        #expect(account.avatarURL == nil)

        let identity = SidebarIdentity(isSampleWorkspace: false, account: account)
        #expect(identity.workspaceName == "Workspace 1")
        #expect(identity.workspaceName == account.workspaceName)
        #expect(identity.monogram == "W")
        #expect(identity.viewer == Person(
            id: "10000000-0000-4000-8000-000000000002",
            displayName: "Human 1",
            avatarURL: nil
        ))
        #expect(identity.workspaceName != SampleWorkspace.name)
    }

    @Test func missingAvatarIsNil() throws {
        let body = Self.viewerBody.replacingOccurrences(of: #""https://example.com/ada.png""#, with: "null")
        let account = try LinearViewerClient.decode(Data(body.utf8), statusCode: 200)
        #expect(account.avatarURL == nil)
    }

    @Test func graphQLErrorsKeepLinearsMessage() async throws {
        let http = FakeHTTP { _ in (401, #"{"errors":[{"message":"Authentication required"}]}"#) }
        let error = await #expect(throws: LinearHTTPError.self) {
            try await LinearViewerClient(transport: http).fetchAccount()
        }
        #expect(error == LinearHTTPError(statusCode: 401, message: "Authentication required"))
    }

    @Test func unreadableBodyReportsTheStatus() {
        let error = #expect(throws: LinearHTTPError.self) {
            try LinearViewerClient.decode(Data("<html>".utf8), statusCode: 502)
        }
        #expect(error?.message == "Linear answered HTTP 502.")
    }

    @Test func sendsTheStoredBearerToken() async throws {
        let http = FakeHTTP { _ in (200, Self.viewerBody) }
        let store = makeStore(http: http, persistence: InMemoryTokenPersistence(tokens))
        try await store.restore()

        let client = LinearViewerClient(transport: AuthorizedTransport(tokenStore: store, base: http))
        _ = try await client.fetchAccount()
        #expect(http.requests(to: LinearEndpoint.graphql).map(\.bearerToken) == ["access-1"])
    }

    /// Acceptance: after Sign Out no tokens and no cached account data are left.
    @Test func signOutRevokesAndLeavesNoTokensOrCache() async throws {
        let http = FakeHTTP { _ in (200, "{}") }
        let persistence = InMemoryTokenPersistence(tokens)
        let store = makeStore(http: http, persistence: persistence)
        try await store.restore()

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("linui-signout-\(UUID().uuidString)", isDirectory: true)
        let cache = root.appendingPathComponent("Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data("rows".utf8).write(to: cache.appendingPathComponent("inbox.json"))
        let suite = "linui-signout-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        defaults.set("cached", forKey: "account.viewer")
        defaults.set(120.0, forKey: PollSettings.activeIntervalKey)

        let revoked = await store.signOut()
        let leftovers = LocalAccountData(directories: [cache]).purge(defaults: defaults)

        #expect(revoked)
        #expect(http.requests(to: LinearEndpoint.revoke).count == 1)
        #expect(persistence.stored.current == nil)
        #expect(await store.isSignedIn == false)
        #expect(leftovers.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        #expect(defaults.object(forKey: "account.viewer") == nil)
        #expect(defaults.double(forKey: PollSettings.activeIntervalKey) == 120)
    }

    private var tokens: OAuthTokens {
        OAuthTokens(
            accessToken: "access-1",
            refreshToken: "refresh-1",
            expiresAt: now.addingTimeInterval(86400)
        )
    }

    private func makeStore(http: FakeHTTP, persistence: InMemoryTokenPersistence) -> TokenStore {
        let now = now
        return TokenStore(
            persistence: persistence,
            client: OAuthTokenClient(clientID: "client-1", transport: http, now: { now }),
            now: { now }
        )
    }
}
