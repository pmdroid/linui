import Foundation
@testable import GitHubAPI
import LinearAPI
import Testing

/// A Keychain with records per location, service and account, which counts
/// the reads that return an item (each one a possible keychain prompt in
/// the login keychain).
private final class MemoryKeychain: KeychainBackend {
    struct Key: Hashable {
        var location: KeychainLocation
        var service: String
        var account: String
    }

    let records = Locked<[Key: Data]>([:])
    let secretReads = Locked(0)
    let dataProtectionUnavailable: Bool

    init(dataProtectionUnavailable: Bool = false) {
        self.dataProtectionUnavailable = dataProtectionUnavailable
    }

    func read(service: String, account: String, in location: KeychainLocation) throws -> KeychainRecord? {
        try check(location)
        guard let data = records.current[Key(location: location, service: service, account: account)] else {
            return nil
        }
        secretReads.withValue { $0 += 1 }
        return KeychainRecord(data: data)
    }

    func write(
        _ data: Data,
        service: String,
        account: String,
        label _: String,
        in location: KeychainLocation
    ) throws {
        try check(location)
        records.withValue { $0[Key(location: location, service: service, account: account)] = data }
    }

    func delete(service: String, account: String, in location: KeychainLocation) throws {
        try check(location)
        records.withValue { $0[Key(location: location, service: service, account: account)] = nil }
    }

    func accounts(service: String, in location: KeychainLocation) throws -> [String] {
        try check(location)
        return records.current.keys.filter { $0.location == location && $0.service == service }.map(\.account)
    }

    func perAccountItems(in location: KeychainLocation) -> [Key] {
        records.current.keys
            .filter { $0.location == location && $0.service != KeychainCredentials.defaultService }
    }

    private func check(_ location: KeychainLocation) throws {
        if dataProtectionUnavailable, location == .dataProtection {
            throw KeychainError.status(KeychainError.missingEntitlement)
        }
    }
}

private let credential = GitHubCredential(
    tokens: GitHubTokens(
        accessToken: "ghu_1",
        refreshToken: "ghr_1",
        expiresAt: Date(timeIntervalSince1970: 1_896_000_000),
        refreshTokenExpiresAt: Date(timeIntervalSince1970: 1_896_000_000)
    ),
    account: GitHubAccount(id: 7, login: "octo", name: "Octo", avatarURL: nil)
)

struct KeychainGitHubCredentialPersistenceTests {
    @Test func theGitHubServiceIsOneOfTheMigratedOnes() {
        #expect(KeychainCredentials.legacyServices
            .contains(KeychainGitHubCredentialPersistence.defaultService))
    }

    @Test func loginItemMovesIntoTheCombinedItemOnce() throws {
        let keychain = MemoryKeychain()
        try keychain.records.withValue {
            $0[MemoryKeychain.Key(
                location: .login,
                service: "com.pmdroid.linui.github-oauth",
                account: "github"
            )] =
                try credential.keychainData()
        }

        let persistence = KeychainGitHubCredentialPersistence(backend: keychain, layout: .macOS)
        #expect(try persistence.load() == credential)
        #expect(keychain.perAccountItems(in: .login).isEmpty)
        #expect(keychain.secretReads.current == 1)

        // The next launch reads the combined item and nothing else.
        let relaunched = KeychainGitHubCredentialPersistence(backend: keychain, layout: .macOS)
        #expect(try relaunched.load() == credential)
        #expect(try relaunched.load() == credential)
        #expect(keychain.secretReads.current == 2)
        #expect(keychain.records.current.keys.map { $0.location } == [.dataProtection])
    }

    @Test func buildWithoutTheAccessGroupKeepsTheLoginItem() throws {
        let keychain = MemoryKeychain(dataProtectionUnavailable: true)
        let legacy = MemoryKeychain.Key(
            location: .login,
            service: "com.pmdroid.linui.github-oauth",
            account: "github"
        )
        try keychain.records.withValue { $0[legacy] = try credential.keychainData() }

        #expect(try KeychainGitHubCredentialPersistence(backend: keychain, layout: .macOS)
            .load() == credential)

        #expect(keychain.records.current[legacy] != nil)
        let relaunched = KeychainGitHubCredentialPersistence(backend: keychain, layout: .macOS)
        #expect(try relaunched.load() == credential)
        try relaunched.delete()
        #expect(try KeychainGitHubCredentialPersistence(backend: keychain, layout: .macOS).load() == nil)
    }

    @Test func sharesTheItemWithLinearAndSignsOutAlone() throws {
        let keychain = MemoryKeychain()
        let credentials = KeychainCredentials(backend: keychain, layout: .macOS)
        let github = KeychainGitHubCredentialPersistence(credentials: credentials)
        let linear = KeychainTokenPersistence(account: "org-1", credentials: credentials)
        let tokens = OAuthTokens(
            accessToken: "a",
            refreshToken: "r",
            expiresAt: Date(timeIntervalSince1970: 1_896_000_000)
        )

        try github.save(credential)
        try linear.save(tokens)
        try github.delete()

        let relaunched = KeychainCredentials(backend: keychain, layout: .macOS)
        #expect(try KeychainGitHubCredentialPersistence(credentials: relaunched).load() == nil)
        #expect(try KeychainTokenPersistence(account: "org-1", credentials: relaunched).load() == tokens)
        #expect(keychain.records.current.count == 1)
    }
}
