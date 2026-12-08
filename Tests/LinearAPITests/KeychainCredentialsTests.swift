import Foundation
@testable import LinearAPI
import Testing

private let linear = KeychainTokenPersistence.defaultService
private let github = "com.pmdroid.linui.github-oauth"

private func tokens(_ name: String) -> OAuthTokens {
    OAuthTokens(
        accessToken: "\(name)-access",
        refreshToken: "\(name)-refresh",
        expiresAt: Date(timeIntervalSince1970: 1_896_086_400)
    )
}

/// What builds before the combined item left: one item per Linear workspace
/// and one for GitHub.
private func seedPerAccountItems(_ keychain: FakeKeychain, in location: KeychainLocation = .login) throws {
    try keychain.seed(tokens("org-1").keychainData(), account: "org-1", in: location)
    try keychain.seed(tokens("org-2").keychainData(), account: "org-2", in: location)
    keychain.seed("github-credential", account: "github", service: github, in: location)
}

/// One launch: a fresh `KeychainCredentials` over the same Keychain, as the
/// app's shared `.system` instance is.
private func launch(_ keychain: FakeKeychain, layout: KeychainLayout = .macOS) -> KeychainCredentials {
    KeychainCredentials(backend: keychain, layout: layout)
}

/// Restores like the app does at launch: every Linear workspace, then GitHub.
private func restoreAll(_ credentials: KeychainCredentials) throws -> [String: OAuthTokens] {
    let vault = KeychainTokenVault(credentials: credentials)
    var restored: [String: OAuthTokens] = [:]
    for account in try vault.storedAccounts() {
        restored[account] = try vault.persistence(account: account).load()
    }
    _ = try credentials.read(service: github, account: "github")
    return restored
}

struct KeychainCredentialsTests {
    // MARK: - Migration

    @Test func loginItemsMoveIntoOneDataProtectionItemOnce() throws {
        let keychain = FakeKeychain()
        try seedPerAccountItems(keychain)

        let restored = try restoreAll(launch(keychain))

        #expect(restored == ["org-1": tokens("org-1"), "org-2": tokens("org-2")])
        let stored = try #require(try keychain.signIns(in: .dataProtection))
        #expect(stored.items[linear]?.keys.sorted() == ["org-1", "org-2"])
        #expect(stored.items[github]?["github"] == Data("github-credential".utf8))
        #expect(stored.legacyItemsRemoved)
        #expect(try keychain.signIns(in: .login) == nil)
        // The login copies are gone once the combined item is safe.
        #expect(keychain.legacyAccounts(in: .login).isEmpty)
        // Migrating read each old item once.
        #expect(keychain.secretReads.current.count == 3)

        // A stray per-account item (from an older build run in between) is
        // not read in again: the next launch reads one item and migrates
        // nothing.
        keychain.seed("stray", account: "org-9", in: .login)
        keychain.secretReads.withValue { $0 = [] }
        #expect(try restoreAll(launch(keychain)).keys.sorted() == ["org-1", "org-2"])
        #expect(keychain.secretReads.current.map { $0.location } == [.dataProtection])
        #expect(keychain.text(account: "org-9", in: .login) == "stray")
    }

    @Test func dataProtectionItemsOfOlderBuildsAreFoldedInToo() throws {
        let keychain = FakeKeychain()
        try keychain.seed(tokens("old").keychainData(), account: "org-1", in: .dataProtection, modified: Date(
            timeIntervalSince1970: 1_700_000_000
        ))
        try keychain.seed(tokens("new").keychainData(), account: "org-1", in: .login, modified: Date(
            timeIntervalSince1970: 1_800_000_000
        ))

        #expect(try restoreAll(launch(keychain)) == ["org-1": tokens("new")])
        #expect(keychain.legacyAccounts(in: .login).isEmpty)
        #expect(keychain.legacyAccounts(in: .dataProtection).isEmpty)
    }

    @Test func buildWithoutTheAccessGroupKeepsTheLoginItems() throws {
        let keychain = FakeKeychain(dataProtectionUnavailable: true)
        try seedPerAccountItems(keychain)

        #expect(try restoreAll(launch(keychain)).keys.sorted() == ["org-1", "org-2"])

        // The sign-ins are in one login item; the per-account login items
        // stay, and nothing went to the data protection keychain.
        let stored = try #require(try keychain.signIns(in: .login))
        #expect(stored.items[linear]?.keys.sorted() == ["org-1", "org-2"])
        #expect(!stored.legacyItemsRemoved)
        #expect(keychain.legacyAccounts(in: .login) == [
            "\(github)/github",
            "\(linear)/org-1",
            "\(linear)/org-2",
        ])

        // The next launch reads the one login item: at most one prompt.
        keychain.secretReads.withValue { $0 = [] }
        #expect(try restoreAll(launch(keychain)).count == 2)
        #expect(keychain.secretReads.current.count == 1)

        // Signing in still works.
        let credentials = launch(keychain)
        try KeychainTokenPersistence(account: "org-3", credentials: credentials).save(tokens("org-3"))
        #expect(try launch(keychain).accounts(service: linear) == ["org-1", "org-2", "org-3"])
    }

    @Test func entitledBuildAfterALoginOnlyBuildMovesEverythingAndCleansUp() throws {
        let keychain = FakeKeychain(dataProtectionUnavailable: true)
        try seedPerAccountItems(keychain)
        _ = try restoreAll(launch(keychain))
        let entitled = FakeKeychain()
        entitled.records.withValue { $0 = keychain.records.current }

        #expect(try restoreAll(launch(entitled)).keys.sorted() == ["org-1", "org-2"])

        #expect(try entitled.signIns(in: .dataProtection)?.legacyItemsRemoved == true)
        #expect(try entitled.signIns(in: .login) == nil)
        #expect(entitled.legacyAccounts(in: .login).isEmpty)
    }

    @Test func aDeniedLegacyItemIsKeptAndTriedAgainNextLaunch() throws {
        let keychain = FakeKeychain()
        try seedPerAccountItems(keychain)
        let denied = FakeKeychain.Key(location: .login, service: linear, account: "org-2")
        keychain.deniedReads.withValue { $0 = [denied] }

        #expect(try restoreAll(launch(keychain)).keys.sorted() == ["org-1"])
        #expect(keychain.text(account: "org-2", in: .login) != nil)
        #expect(try keychain.signIns(in: .dataProtection)?.unread == [LegacyKey(
            service: linear,
            account: "org-2"
        )])

        keychain.deniedReads.withValue { $0 = [] }
        #expect(try restoreAll(launch(keychain)).keys.sorted() == ["org-1", "org-2"])
        #expect(keychain.legacyAccounts(in: .login).isEmpty)
        #expect(try keychain.signIns(in: .dataProtection)?.unread.isEmpty == true)
    }

    @Test func aDeniedPromptIsNotShownAgainInTheSameLaunch() throws {
        let keychain = FakeKeychain(dataProtectionUnavailable: true)
        try keychain.seed(
            JSONEncoder().encode(StoredSignIns()),
            account: KeychainCredentials.account,
            service: KeychainCredentials.defaultService,
            in: .login
        )
        keychain.deniedReads.withValue {
            $0 = [FakeKeychain.Key(
                location: .login,
                service: KeychainCredentials.defaultService,
                account: KeychainCredentials.account
            )]
        }
        let credentials = launch(keychain)
        let userCanceled = KeychainError.status(KeychainError.userCanceled)

        #expect(throws: userCanceled) { try credentials.accounts(service: linear) }
        keychain.deniedReads.withValue { $0 = [] }
        // GitHub's restore right after doesn't ask again.
        #expect(throws: userCanceled) { try credentials.read(service: github, account: "github") }
    }

    @Test func anItemWithMissingFieldsStillReads() throws {
        let keychain = FakeKeychain()
        let data = try Data(
            #"{"items":{"\#(linear)":{"org-1":"\#(tokens("org-1").keychainData().base64EncodedString())"}}}"#
                .utf8
        )
        keychain.seed(
            data,
            account: KeychainCredentials.account,
            service: KeychainCredentials.defaultService,
            in: .dataProtection
        )

        #expect(try restoreAll(launch(keychain)) == ["org-1": tokens("org-1")])
    }

    // MARK: - After launch

    @Test func tokenRequestsAndRotationsDontReadTheKeychain() async throws {
        let keychain = FakeKeychain()
        let credentials = launch(keychain)
        try credentials.write(tokens("org-1").keychainData(), service: linear, account: "org-1")
        try credentials.write(Data("github-credential".utf8), service: github, account: "github")
        keychain.secretReads.withValue { $0 = [] }

        let relaunched = launch(keychain)
        let store = TokenStore(
            persistence: KeychainTokenPersistence(account: "org-1", credentials: relaunched),
            client: OAuthTokenClient(clientID: "client", transport: FakeHTTP { _ in (500, "") })
        )
        #expect(try await store.restore())
        #expect(try relaunched.read(service: github, account: "github") != nil)
        #expect(keychain.secretReads.current.count == 1)

        // Polls ask for the token many times; none of them reads.
        for _ in 0 ..< 20 {
            #expect(try await store.accessToken() == "org-1-access")
        }
        // A rotated token is written to the combined item only.
        try await store.signIn(with: tokens("org-1-rotated"))
        #expect(keychain.secretReads.current.count == 1)
        #expect(try keychain.signIns(in: .dataProtection)?.items[github]?["github"] != nil)
        #expect(try KeychainTokenPersistence(account: "org-1", credentials: launch(keychain)).load()
            == tokens("org-1-rotated"))
        #expect(keychain.legacyAccounts(in: .dataProtection).isEmpty)
        #expect(keychain.records.current.keys.map { $0.location } == [.dataProtection])
    }

    @Test func appsKeepEachOthersGrantsAndRejectStaleUpdates() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lockURL = directory.appendingPathComponent("sign-ins.lock")
        let keychain = FakeKeychain()
        let inbox = KeychainCredentials(backend: keychain, layout: .macOS, coordinationURL: lockURL)
        let agents = KeychainCredentials(backend: keychain, layout: .macOS, coordinationURL: lockURL)
        let inboxVault = KeychainTokenVault(credentials: inbox)
        let agentsVault = KeychainTokenVault(credentials: agents)
        let inboxGrant = KeychainTokenPersistence(account: "org-1", credentials: inbox)
        let agentsGrant = KeychainTokenPersistence(account: "org-1", credentials: agents)
        let original = tokens("org-1")
        let refreshed = tokens("fresh")

        try inboxGrant.save(original)
        #expect(try agentsGrant.load() == original)
        try agentsVault.persistence(account: "org-2").save(tokens("org-2"))
        #expect(try inboxGrant.update(refreshed, replacing: original) == refreshed)
        #expect(try agentsGrant.update(nil, replacing: original) == refreshed)
        #expect(try agentsVault.storedAccounts() == ["org-1", "org-2"])

        try agentsGrant.delete()
        #expect(try inboxGrant.update(tokens("stale"), replacing: refreshed) == nil)
        #expect(try inboxVault.storedAccounts() == ["org-2"])
    }

    @Test func aFailedWriteLeavesTheStoredSignInsAsTheyWere() throws {
        let keychain = FakeKeychain()
        let credentials = launch(keychain)
        try credentials.write(Data("one".utf8), service: linear, account: "org-1")
        keychain.failWrites.withValue { $0 = [.dataProtection] }

        #expect(throws: KeychainError.self) {
            try credentials.write(Data("two".utf8), service: linear, account: "org-2")
        }

        #expect(try credentials.accounts(service: linear) == ["org-1"])
    }

    // MARK: - Linear entries

    @Test func signingOutOfOneWorkspaceKeepsTheOthers() throws {
        let keychain = FakeKeychain()
        let credentials = launch(keychain)
        let vault = KeychainTokenVault(credentials: credentials)
        try vault.persistence(account: "org-1").save(tokens("org-1"))
        try vault.persistence(account: "org-2").save(tokens("org-2"))
        try credentials.write(Data("github".utf8), service: github, account: "github")

        try vault.persistence(account: "org-1").delete()

        #expect(try vault.storedAccounts() == ["org-2"])
        #expect(try vault.persistence(account: "org-1").load() == nil)
        let relaunched = KeychainTokenVault(backend: keychain, layout: .macOS)
        #expect(try relaunched.storedAccounts() == ["org-2"])
        #expect(try relaunched.persistence(account: "org-2").load() == tokens("org-2"))

        // Signing out of the last one leaves an item without secrets.
        try vault.persistence(account: "org-2").delete()
        let stored = try #require(try keychain.signIns(in: .dataProtection))
        #expect(stored.items[linear] == nil)
        #expect(stored.items[github]?["github"] == Data("github".utf8))
    }

    @Test func legacyAccountIsListedUntilItMoves() throws {
        let keychain = FakeKeychain()
        try keychain.seed(
            tokens("w1").keychainData(),
            account: KeychainTokenPersistence.legacyAccount,
            in: .login
        )
        let persistence = KeychainTokenPersistence(
            account: KeychainTokenPersistence.legacyAccount,
            backend: keychain,
            layout: .macOS
        )

        #expect(try persistence.load() == tokens("w1"))
        #expect(try persistence.storedAccounts() == ["linear"])
        #expect(persistence.service == "com.pmdroid.linui.linear-oauth")
    }
}
