import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Signs in to both of finear's fixture organizations through its OAuth
/// consent page, the way LinUI signs in to two Linear workspaces, then
/// switches between them.
///
/// Off unless `LINUI_FINEAR_URL` names finear's GraphQL endpoint, for
/// example `http://127.0.0.1:4471/graphql`. finear seeds the LinUI inbox in
/// Workspace 1 only, so Workspace 2's inbox must not show any of its rows.
/// finear has no API for notifications: to see a Workspace 2 row as well,
/// insert one into its `notifications` table for organization and user
/// `2000…0001`/`2000…0002` and name it in `LINUI_FINEAR_SECONDARY_NOTIFICATION`.
@MainActor
@Suite(.enabled(if: finearGraphQL != nil))
struct FinearWorkspacesTests {
    /// finear's public PKCE fixture client.
    private static let config = OAuthClientConfig(
        linearClientID: "30000000-0000-4000-8000-000000000002",
        linearRedirectURI: "http://127.0.0.1:5555/callback",
        scopes: ["read", "write"],
        githubClientID: "unused"
    )

    /// finear's `fixtureIds`: the organization, its user and its team.
    private static let primary = (
        organization: "10000000-0000-4000-8000-000000000001",
        user: "10000000-0000-4000-8000-000000000002"
    )
    private static let secondary = (
        organization: "20000000-0000-4000-8000-000000000001",
        user: "20000000-0000-4000-8000-000000000002"
    )

    @Test func signInToBothOrganizationsAndSwitch() async throws {
        let graphQL = try #require(finearGraphQL)
        let base = try #require(URL(string: "/", relativeTo: graphQL)?.absoluteURL)
        let http = URLSessionTransport(session: NoRedirects.session())
        let client = OAuthTokenClient(
            clientID: Self.config.linearClientID,
            transport: http,
            tokenURL: base.appending(path: "oauth/token"),
            revokeURL: base.appending(path: "oauth/revoke")
        )
        let keychain = FakeKeychain()
        let grants = LinearWorkspaceGrants(
            vault: KeychainTokenVault(backend: keychain, layout: .macOS),
            client: client,
            transport: http,
            fetchAccount: { LinearViewerClient(transport: $0, endpoint: graphQL) }
        )
        let defaults = try #require(UserDefaults(suiteName: "FinearWorkspacesTests-\(UUID().uuidString)"))
        let workspaces = LinearWorkspaces(grants: grants, caches: TestWorkspaceCaches(), defaults: defaults)
        let signIn = LinearSignIn(config: Self.config, tokenClient: client, grants: grants)

        for org in [Self.primary, Self.secondary] {
            let authorization = try LinearAuthorization(
                config: Self.config,
                authorizeEndpoint: base.appending(path: "oauth/authorize")
            )
            let callback = try await consent(
                to: authorization,
                organization: org.organization,
                user: org.user,
                http: http
            )
            try await signIn.complete(authorization, callback: callback)
            await workspaces.didSignIn()
        }

        // Two grants, two Keychain items, one per organization.
        let accounts = try KeychainTokenVault(backend: keychain, layout: .macOS).storedAccounts()
        #expect(accounts == [Self.primary.organization, Self.secondary.organization])
        let first = try #require(workspaces.workspace(Self.primary.organization)?.account)
        let second = try #require(workspaces.workspace(Self.secondary.organization)?.account)
        #expect(first.workspaceName == "Workspace 1")
        #expect(first.workspaceURLKey == "eng")
        #expect(first.name == "Human 1")
        #expect(second.workspaceName == "Workspace 2")
        #expect(second.workspaceURLKey == "other")
        #expect(second.name == "Human 2")

        // Switching shows each organization's inbox only.
        workspaces.select(Self.primary.organization)
        #expect(SidebarIdentity(isSampleWorkspace: false, account: workspaces.selected?.account)
            .workspaceName == "Workspace 1")
        let primaryRows = try await inbox(of: workspaces.selected, endpoint: graphQL)
        #expect(!primaryRows.isEmpty)

        workspaces.select(Self.secondary.organization)
        #expect(SidebarIdentity(isSampleWorkspace: false, account: workspaces.selected?.account)
            .workspaceName == "Workspace 2")
        let secondaryRows = try await inbox(of: workspaces.selected, endpoint: graphQL)
        #expect(Set(primaryRows).isDisjoint(with: secondaryRows))
        if let row = ProcessInfo.processInfo.environment["LINUI_FINEAR_SECONDARY_NOTIFICATION"] {
            #expect(secondaryRows.contains(row))
            #expect(!primaryRows.contains(row))
        }

        // Signing out of Workspace 1 revokes only its grant.
        let removed = try #require(workspaces.workspace(Self.primary.organization)?.tokenStore)
        let revokedToken = try await removed.accessToken()
        #expect(await workspaces.remove(Self.primary.organization))
        #expect(try KeychainTokenVault(backend: keychain, layout: .macOS).storedAccounts()
            == [Self.secondary.organization])
        await #expect(throws: (any Error).self) {
            try await LinearViewerClient(
                transport: BearerTransport(token: revokedToken, base: http),
                endpoint: graphQL
            ).fetchAccount()
        }
        #expect(try await inbox(of: workspaces.selected, endpoint: graphQL) == secondaryRows)
    }

    private func inbox(of workspace: LinearWorkspaces.Workspace?, endpoint: URL) async throws -> [String] {
        let workspace = try #require(workspace)
        let transport = AuthorizedTransport(tokenStore: workspace.tokenStore, base: URLSessionTransport())
        return try await LinearInboxClient(transport: transport, endpoint: endpoint).fetchInbox().items
            .map(\.id)
    }

    /// Opens finear's consent page and allows the organization, as the user
    /// would on Linear's authorize page. Returns the redirect with the code.
    private func consent(
        to authorization: LinearAuthorization,
        organization: String,
        user: String,
        http: URLSessionTransport
    ) async throws -> URL {
        let (page, _) = try await http.send(URLRequest(url: authorization.url))
        let html = try #require(String(bytes: page, encoding: .utf8))
        let nonce = try #require(html.firstMatch(of: /name="consent" value="([^"]+)"/)?.1)
        // The page has one form per organization, its teams ticked. Allow
        // submits the chosen organization's form as it is.
        let chosen = try #require(html.components(separatedBy: "<form").first { $0.contains(organization) })
        let teams = chosen.matches(of: /name="team_id" value="([^"]+)" checked/).map { String($0.1) }
        var consentURL = try #require(URLComponents(url: authorization.url, resolvingAgainstBaseURL: false))
        consentURL.query = nil
        var request = try URLRequest(url: #require(consentURL.url))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "consent", value: String(nonce)),
            URLQueryItem(name: "decision", value: "allow"),
            URLQueryItem(name: "workspace_id", value: organization),
            URLQueryItem(name: "user_id", value: user),
        ] + teams.map { URLQueryItem(name: "team_id", value: $0) }
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        let (_, response) = try await http.send(request)
        #expect(response.statusCode == 302)
        let location = try #require(response.value(forHTTPHeaderField: "Location"))
        return try #require(URL(string: location))
    }
}

private let finearGraphQL: URL? = ProcessInfo.processInfo.environment["LINUI_FINEAR_URL"]
    .flatMap(URL.init(string:))

/// Hands redirects back to the caller, so the consent's 302 to the loopback
/// callback is read instead of followed.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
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
