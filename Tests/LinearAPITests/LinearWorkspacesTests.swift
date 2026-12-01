import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

// Two Linear workspaces on one fake server. Every token starts with its
// workspace's prefix ("w1", "w2"); workspace wN is organization "org-N" with
// user "user-N", like finear's two fixture organizations.

private let later = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 24 * 60 * 60).rounded())

private func grant(_ prefix: String, _ generation: Int = 1, expiresAt: Date = later) -> OAuthTokens {
    OAuthTokens(
        accessToken: "\(prefix)-access-\(generation)",
        refreshToken: "\(prefix)-refresh-\(generation)",
        expiresAt: expiresAt
    )
}

private func viewerJSON(_ prefix: String) -> String {
    let number = prefix.dropFirst()
    return """
    {"data":{"viewer":{"id":"user-\(number)","name":"Human \(number)","displayName":"human\(number)",\
    "email":"human\(number)@example.test","avatarUrl":null,\
    "organization":{"id":"org-\(number)","name":"Workspace \(number)","urlKey":"ws\(number)"}}}}
    """
}

private func inboxJSON(_ prefix: String) -> String {
    let nodes = (1 ... 2).map { index in
        """
        {"__typename":"IssueNotification","id":"\(prefix)-n\(index)","type":"issueComment",\
        "category":"commentsAndReplies","readAt":null,"createdAt":"2026-11-30T12:00:0\(index)Z",\
        "issue":{"id":"\(prefix)-issue-\(index)","identifier":"ENG-\(index)","title":"T","project":null}}
        """
    }
    return """
    {"data":{"inboxNotifications":{"pageInfo":{"hasNextPage":false,"endCursor":null},\
    "nodes":[\(nodes.joined(separator: ","))]}}}
    """
}

/// Answers by token prefix. Refreshing a prefix in `rejectRefresh` fails
/// with `invalid_grant`; `viewerFails` makes `viewer` answer HTTP 500.
private func twoWorkspaces(
    rejectRefresh: Set<String> = [],
    viewerFails: Locked<Bool> = Locked(false)
) -> FakeHTTP.Handler {
    { request in
        if request.url == LinearEndpoint.revoke {
            return (200, "{}")
        }
        if request.url == LinearEndpoint.token {
            let refresh = request.formFields["refresh_token"] ?? ""
            let prefix = String(refresh.prefix(2))
            if rejectRefresh.contains(prefix) {
                return (400, #"{"error":"invalid_grant"}"#)
            }
            return (200, tokenResponse(access: "\(prefix)-access-2", refresh: "\(prefix)-refresh-2"))
        }
        let prefix = String((request.bearerToken ?? "").prefix(2))
        guard ["w1", "w2"].contains(prefix) else {
            return (401, #"{"errors":[{"message":"Authentication required"}]}"#)
        }
        let body = request.httpBody.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        if body.contains("LinUIViewer") {
            return viewerFails.current ? (500, "{}") : (200, viewerJSON(prefix))
        }
        return (200, inboxJSON(prefix))
    }
}

/// In-memory offline caches, one per workspace id.
final class TestWorkspaceCaches: WorkspaceCacheProviding {
    let caches = Locked<[String: InMemoryWorkspaceCache]>([:])

    func cache(for workspaceID: String) -> WorkspaceCacheSync {
        let cache = caches.withValue { caches in
            if let existing = caches[workspaceID] {
                return existing
            }
            let created = InMemoryWorkspaceCache()
            caches[workspaceID] = created
            return created
        }
        return WorkspaceCacheSync(cache: cache)
    }

    func removeCaches(keeping workspaceIDs: [String]) {
        caches.withValue { $0 = $0.filter { workspaceIDs.contains($0.key) } }
    }

    func snapshot(_ workspaceID: String) async -> WorkspaceSnapshot? {
        await caches.current[workspaceID]?.snapshot
    }
}

@MainActor
private struct Harness {
    let http: FakeHTTP
    let keychain = FakeKeychain()
    let caches = TestWorkspaceCaches()
    let defaults: UserDefaults
    let grants: LinearWorkspaceGrants
    let workspaces: LinearWorkspaces

    init(
        rejectRefresh: Set<String> = [],
        viewerFails: Locked<Bool> = Locked(false),
        defaults: UserDefaults? = nil,
        seed: (FakeKeychain) throws -> Void = { _ in }
    ) throws {
        http = FakeHTTP(handler: twoWorkspaces(rejectRefresh: rejectRefresh, viewerFails: viewerFails))
        try seed(keychain)
        self.defaults = defaults ?? UserDefaults(suiteName: "LinearWorkspacesTests-\(UUID().uuidString)")!
        let client = OAuthTokenClient(clientID: "client-1", transport: http)
        grants = LinearWorkspaceGrants(
            vault: KeychainTokenVault(backend: keychain, layout: .macOS),
            client: client,
            transport: http,
            makeStore: { TokenStore(persistence: $0, client: client, refreshRetries: 0, sleep: { _ in }) }
        )
        workspaces = LinearWorkspaces(grants: grants, caches: caches, defaults: self.defaults)
    }

    /// Signs in the way `LinearSignIn` does: the exchanged tokens go to the grants.
    func signIn(_ tokens: OAuthTokens) async throws {
        try await grants.save(tokens)
        await workspaces.didSignIn()
    }

    var storedAccounts: [String] {
        get throws {
            try KeychainTokenVault(backend: keychain, layout: .macOS).storedAccounts()
        }
    }

    func storedTokens(_ account: String) throws -> OAuthTokens? {
        try KeychainTokenPersistence(account: account, backend: keychain, layout: .macOS).load()
    }

    func inbox(of workspace: LinearWorkspaces.Workspace) async throws -> [String] {
        let transport = AuthorizedTransport(tokenStore: workspace.tokenStore, base: http)
        return try await LinearInboxClient(transport: transport).fetchInbox().items.map(\.id)
    }

    var revokedTokens: [String] {
        http.requests(to: LinearEndpoint.revoke).compactMap { $0.formFields["token"] }
    }
}

@MainActor
struct LinearWorkspacesTests {
    // MARK: - Two grants

    @Test func secondSignInAddsASecondKeychainItem() async throws {
        let harness = try Harness()

        try await harness.signIn(grant("w1"))
        try await harness.signIn(grant("w2"))

        #expect(try harness.storedAccounts == ["org-1", "org-2"])
        #expect(try harness.storedTokens("org-1") == grant("w1"))
        #expect(try harness.storedTokens("org-2") == grant("w2"))
        #expect(try harness.storedTokens(KeychainTokenPersistence.legacyAccount) == nil)
        // Both grants are in the one sign-in item.
        let stored = try harness.keychain.signIns(in: .dataProtection)
        #expect(stored?.items[KeychainTokenPersistence.defaultService]?.keys.sorted() == ["org-1", "org-2"])
        #expect(harness.workspaces.workspaces.map(\.id) == ["org-1", "org-2"])
        #expect(harness.workspaces.workspaces.map(\.account?.workspaceName) == ["Workspace 1", "Workspace 2"])
        // The newest sign-in is shown.
        #expect(harness.workspaces.selectedID == "org-2")
        #expect(harness.revokedTokens.isEmpty)
    }

    @Test func signingInToTheSameWorkspaceAgainReplacesOnlyItsItem() async throws {
        let harness = try Harness()
        try await harness.signIn(grant("w1"))
        try await harness.signIn(grant("w2"))

        try await harness.signIn(grant("w1", 3))

        #expect(try harness.storedAccounts == ["org-1", "org-2"])
        #expect(try harness.storedTokens("org-1") == grant("w1", 3))
        #expect(try harness.storedTokens("org-2") == grant("w2"))
        #expect(harness.workspaces.workspaces.count == 2)
        #expect(harness.workspaces.selectedID == "org-1")
    }

    @Test func bothWorkspacesComeBackAfterRelaunch() async throws {
        let first = try Harness()
        try await first.signIn(grant("w1"))
        try await first.signIn(grant("w2"))
        first.workspaces.select("org-1")
        let keychain = first.keychain

        let relaunched = try Harness(defaults: first.defaults) { fresh in
            fresh.records.withValue { $0 = keychain.records.current }
        }
        #expect(try await relaunched.workspaces.restore())

        #expect(relaunched.workspaces.workspaces.map(\.id) == ["org-1", "org-2"])
        // Named from the saved list before any network request.
        #expect(relaunched.workspaces.workspaces.map(\.account?.workspaceName) == [
            "Workspace 1",
            "Workspace 2",
        ])
        #expect(relaunched.workspaces.selectedID == "org-1")
        #expect(relaunched.http.requests.current.isEmpty)
    }

    @Test func aSignInWhoseWorkspaceCantBeLoadedIsRevokedAndNotStored() async throws {
        let harness = try Harness(viewerFails: Locked(true))

        await #expect(throws: LinearSignInError.self) {
            try await harness.grants.save(grant("w1"))
        }

        #expect(try harness.storedAccounts.isEmpty)
        #expect(harness.revokedTokens == ["w1-refresh-1"])
        #expect(await harness.workspaces.didSignIn() == nil)
    }

    // MARK: - Legacy item

    @Test func legacyLinearItemMovesToItsWorkspaceOnUpgrade() async throws {
        let harness = try Harness { keychain in
            try keychain.seed(grant("w1").keychainData(), account: "linear", in: .login)
        }

        #expect(try await harness.workspaces.restore())

        #expect(try harness.storedAccounts == ["org-1"])
        #expect(try harness.storedTokens("org-1") == grant("w1"))
        let workspace = try #require(harness.workspaces.selected)
        #expect(workspace.id == "org-1")
        #expect(workspace.account?.userID == "user-1")
        // Still signed in to that workspace, with the same grant.
        #expect(try await workspace.tokenStore.accessToken() == "w1-access-1")
        #expect(try await harness.inbox(of: workspace) == ["w1-n1", "w1-n2"])
        #expect(harness.revokedTokens.isEmpty)
        // A second sign-in now adds a second item instead of replacing this one.
        try await harness.signIn(grant("w2"))
        #expect(try harness.storedAccounts == ["org-1", "org-2"])
    }

    @Test func legacyItemKeepsWorkingOfflineAndMovesOnceLinearAnswers() async throws {
        let offline = Locked(true)
        let harness = try Harness(viewerFails: offline) { keychain in
            try keychain.seed(grant("w1").keychainData(), account: "linear", in: .login)
        }

        #expect(try await harness.workspaces.restore())
        #expect(try harness.storedAccounts == ["linear"])
        let legacy = try #require(harness.workspaces.selected)
        #expect(legacy.isAwaitingMigration)
        #expect(legacy.accountError != nil)
        #expect(try await harness.inbox(of: legacy) == ["w1-n1", "w1-n2"])

        offline.withValue { $0 = false }
        await harness.workspaces.loadAccounts()

        #expect(try harness.storedAccounts == ["org-1"])
        #expect(harness.workspaces.selectedID == "org-1")
        #expect(harness.workspaces.selected?.tokenStore === legacy.tokenStore)
    }

    @Test func legacyCopyOfAnAlreadyMovedGrantIsDroppedWithoutRevoking() async throws {
        let harness = try Harness { keychain in
            try keychain.seed(grant("w1").keychainData(), account: "linear", in: .login)
            try keychain.seed(grant("w1").keychainData(), account: "org-1", in: .login)
        }

        #expect(try await harness.workspaces.restore())

        #expect(try harness.storedAccounts == ["org-1"])
        #expect(harness.workspaces.workspaces.map(\.id) == ["org-1"])
        #expect(harness.revokedTokens.isEmpty)
    }

    // MARK: - Switching

    @Test func switchingSelectsThatWorkspacesTokenInboxAndCache() async throws {
        let harness = try Harness()
        try await harness.signIn(grant("w1"))
        try await harness.signIn(grant("w2"))
        let workspaces = harness.workspaces

        workspaces.select("org-1")
        var selected = try #require(workspaces.selected)
        #expect(try await harness.inbox(of: selected) == ["w1-n1", "w1-n2"])
        #expect(harness.http.requests.current.last?.bearerToken == "w1-access-1")

        workspaces.select("org-2")
        selected = try #require(workspaces.selected)
        #expect(selected.account?.workspaceName == "Workspace 2")
        let rows = try await harness.inbox(of: selected)
        #expect(rows == ["w2-n1", "w2-n2"])
        #expect(harness.http.requests.current.last?.bearerToken == "w2-access-1")

        // Each workspace's poll lands in its own cache, owned by workspace and user.
        let cache = try #require(selected.cache)
        await cache.restore()
        let transport = AuthorizedTransport(tokenStore: selected.tokenStore, base: harness.http)
        try await cache.record(items: LinearInboxClient(transport: transport).fetchInbox().items)
        let stored = await harness.caches.snapshot("org-2")
        #expect(Set(stored?.items.map(\.id) ?? []) == ["w2-n1", "w2-n2"])
        #expect(stored?.ownerID == WorkspaceCacheSync.ownerKey(workspaceID: "org-2", userID: "user-2"))
        #expect(await harness.caches.snapshot("org-1")?.items.isEmpty ?? true)

        // Unknown ids don't change the selection.
        workspaces.select("org-9")
        #expect(workspaces.selectedID == "org-2")
    }

    // MARK: - Signing out

    @Test func removingOneWorkspaceLeavesTheOtherSignedIn() async throws {
        let harness = try Harness()
        try await harness.signIn(grant("w1"))
        try await harness.signIn(grant("w2"))
        harness.workspaces.select("org-1")
        let survivor = try #require(harness.workspaces.workspace("org-2"))
        await survivor.cache?.restore()
        await survivor.cache?.record(items: [Self.item("w2-n1"), Self.item("w2-n2")])
        let removedCache = try #require(harness.workspaces.workspace("org-1")?.cache)
        await removedCache.restore()
        await removedCache.record(items: [Self.item("w1-n1")])

        #expect(await harness.workspaces.remove("org-1"))

        #expect(harness.revokedTokens == ["w1-refresh-1"])
        #expect(try harness.storedAccounts == ["org-2"])
        #expect(try harness.storedTokens("org-2") == grant("w2"))
        #expect(harness.workspaces.workspaces.map(\.id) == ["org-2"])
        #expect(harness.workspaces.selectedID == "org-2")
        #expect(await harness.caches.snapshot("org-1") == nil)
        #expect(await harness.caches.snapshot("org-2")?.items.count == 2)
        #expect(try await survivor.tokenStore.accessToken() == "w2-access-1")
        #expect(!harness.workspaces.isEmpty)
    }

    @Test func removingEveryWorkspaceSignsOutOfAll() async throws {
        let harness = try Harness()
        try await harness.signIn(grant("w1"))
        try await harness.signIn(grant("w2"))

        #expect(await harness.workspaces.removeAll())

        #expect(Set(harness.revokedTokens) == ["w1-refresh-1", "w2-refresh-1"])
        #expect(try harness.storedAccounts.isEmpty)
        #expect(harness.workspaces.isEmpty)
        #expect(harness.workspaces.selectedID == nil)
        #expect(harness.caches.caches.current.isEmpty)
        #expect(LinearWorkspaceDirectory.load(from: harness.defaults).entries.isEmpty)
    }

    @Test func aRefusedRefreshTokenEndsOnlyThatWorkspace() async throws {
        let harness = try Harness(rejectRefresh: ["w1"])
        try await harness.signIn(grant("w1", expiresAt: Date(timeIntervalSince1970: 0)))
        try await harness.signIn(grant("w2"))
        let workspaces = harness.workspaces
        let ended = Locked<[String]>([])
        let follower = Task { @MainActor in
            await workspaces.follow { workspace in ended.withValue { $0.append(workspace.id) } }
        }
        defer { follower.cancel() }
        let expired = try #require(workspaces.workspace("org-1"))

        await #expect(throws: TokenStoreError.signedOut) {
            try await expired.tokenStore.accessToken()
        }

        try await eventually { ended.current == ["org-1"] }
        #expect(workspaces.workspaces.map(\.id) == ["org-2"])
        #expect(workspaces.selectedID == "org-2")
        #expect(try harness.storedAccounts == ["org-2"])
        let other = try #require(workspaces.selected)
        #expect(try await harness.inbox(of: other) == ["w2-n1", "w2-n2"])
    }

    @Test func refreshingOneWorkspaceRewritesOnlyItsItem() async throws {
        let harness = try Harness()
        try await harness.signIn(grant("w1", expiresAt: Date(timeIntervalSince1970: 0)))
        try await harness.signIn(grant("w2"))
        let expired = try #require(harness.workspaces.workspace("org-1"))

        #expect(try await expired.tokenStore.accessToken() == "w1-access-2")

        #expect(try harness.storedTokens("org-1")?.refreshToken == "w1-refresh-2")
        #expect(try harness.storedTokens("org-2") == grant("w2"))
    }

    private static func item(_ id: String) -> InboxItem {
        InboxItem(
            id: id,
            type: "issueComment",
            category: .issue,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            actor: Person(id: "actor", displayName: "Actor", avatarURL: nil),
            title: "Title \(id)"
        )
    }
}
