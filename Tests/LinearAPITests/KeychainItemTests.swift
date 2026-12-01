import Foundation
@testable import LinearAPI
import Testing

/// The Keychain as `KeychainItem` sees it: records per location, service and
/// account. It can fail writes, and act like an ad-hoc signed Mac build that
/// gets `errSecMissingEntitlement` from the data protection keychain.
final class FakeKeychain: KeychainBackend {
    struct Key: Hashable {
        var location: KeychainLocation
        var service: String
        var account: String
    }

    let records = Locked<[Key: KeychainRecord]>([:])
    let labels = Locked<[Key: String]>([:])
    let failWrites = Locked<Set<KeychainLocation>>([])
    let dataProtectionUnavailable: Bool
    private let clock = Locked(Date(timeIntervalSince1970: 1_796_000_000))

    init(dataProtectionUnavailable: Bool = false) {
        self.dataProtectionUnavailable = dataProtectionUnavailable
    }

    func seed(
        _ text: String,
        account: String = "linear",
        service: String = KeychainTokenPersistence.defaultService,
        in location: KeychainLocation,
        modified: Date? = nil,
        isCurrentLayout: Bool = true
    ) {
        seed(
            Data(text.utf8),
            account: account,
            service: service,
            in: location,
            modified: modified,
            isCurrentLayout: isCurrentLayout
        )
    }

    func seed(
        _ data: Data,
        account: String = "linear",
        service: String = KeychainTokenPersistence.defaultService,
        in location: KeychainLocation,
        modified: Date? = nil,
        isCurrentLayout: Bool = true
    ) {
        let key = Key(location: location, service: service, account: account)
        records.withValue {
            $0[key] = KeychainRecord(
                data: data,
                modified: modified,
                isCurrentLayout: isCurrentLayout
            )
        }
    }

    func text(
        account: String = "linear",
        service: String = KeychainTokenPersistence.defaultService,
        in location: KeychainLocation
    ) -> String? {
        records.current[Key(location: location, service: service, account: account)]
            .flatMap { String(bytes: $0.data, encoding: .utf8) }
    }

    func record(account: String = "linear", in location: KeychainLocation) -> KeychainRecord? {
        records.current[Key(
            location: location,
            service: KeychainTokenPersistence.defaultService,
            account: account
        )]
    }

    func read(service: String, account: String, in location: KeychainLocation) throws -> KeychainRecord? {
        try check(location)
        return records.current[Key(location: location, service: service, account: account)]
    }

    func write(
        _ data: Data,
        service: String,
        account: String,
        label: String,
        in location: KeychainLocation
    ) throws {
        try check(location)
        if failWrites.current.contains(location) {
            throw KeychainError.status(KeychainError.authFailed)
        }
        let key = Key(location: location, service: service, account: account)
        let modified = clock.withValue { date in
            date = date.addingTimeInterval(1)
            return date
        }
        records.withValue { $0[key] = KeychainRecord(data: data, modified: modified, isCurrentLayout: true) }
        labels.withValue { $0[key] = label }
    }

    func delete(service: String, account: String, in location: KeychainLocation) throws {
        try check(location)
        records.withValue { $0[Key(location: location, service: service, account: account)] = nil }
    }

    func accounts(service: String, in location: KeychainLocation) throws -> [String] {
        try check(location)
        return records.current.keys
            .filter { $0.location == location && $0.service == service }
            .map(\.account)
    }

    private func check(_ location: KeychainLocation) throws {
        if dataProtectionUnavailable, location == .dataProtection {
            throw KeychainError.status(KeychainError.missingEntitlement)
        }
    }
}

private func macItem(_ keychain: FakeKeychain, account: String = "linear") -> KeychainItem {
    KeychainItem(
        service: KeychainTokenPersistence.defaultService,
        account: account,
        label: KeychainTokenPersistence.label,
        backend: keychain,
        layout: .macOS
    )
}

private let earlier = Date(timeIntervalSince1970: 1_700_000_000)
private let later = Date(timeIntervalSince1970: 1_800_000_000)

struct KeychainItemTests {
    @Test func macOSWritesAndReadsTheLoginKeychain() throws {
        let keychain = FakeKeychain()
        let item = macItem(keychain)

        try item.write(Data("tokens-1".utf8))

        #expect(keychain.text(in: .login) == "tokens-1")
        #expect(keychain.text(in: .dataProtection) == nil)
        #expect(keychain.labels.current.values.first == "LinUI Linear sign-in")
        #expect(try item.read() == Data("tokens-1".utf8))
    }

    @Test func readWithNoItemAnywhereIsNil() throws {
        #expect(try macItem(FakeKeychain()).read() == nil)
    }

    @Test func dataProtectionItemMovesToTheLoginKeychainOnRead() throws {
        let keychain = FakeKeychain()
        keychain.seed("from-team-build", in: .dataProtection)

        let data = try macItem(keychain).read()

        #expect(data == Data("from-team-build".utf8))
        #expect(keychain.text(in: .login) == "from-team-build")
        #expect(keychain.record(in: .login)?.isCurrentLayout == true)
        #expect(keychain.text(in: .dataProtection) == nil)
    }

    @Test func newerDataProtectionCopyReplacesAnOlderLoginItem() throws {
        let keychain = FakeKeychain()
        keychain.seed("old-fallback", in: .login, modified: earlier)
        keychain.seed("newer", in: .dataProtection, modified: later)

        #expect(try macItem(keychain).read() == Data("newer".utf8))
        #expect(keychain.text(in: .login) == "newer")
        #expect(keychain.text(in: .dataProtection) == nil)
    }

    @Test func newerLoginItemWinsAndTheStaleCopyIsDeleted() throws {
        let keychain = FakeKeychain()
        keychain.seed("current", in: .login, modified: later)
        keychain.seed("stale", in: .dataProtection, modified: earlier)

        #expect(try macItem(keychain).read() == Data("current".utf8))
        #expect(keychain.text(in: .login) == "current")
        #expect(keychain.text(in: .dataProtection) == nil)
    }

    @Test func loginItemFromTheOldFallbackIsRewrittenWithTheCurrentAccessList() throws {
        let keychain = FakeKeychain()
        keychain.seed("fallback", in: .login, isCurrentLayout: false)

        #expect(try macItem(keychain).read() == Data("fallback".utf8))
        #expect(keychain.record(in: .login)?.isCurrentLayout == true)
        #expect(keychain.text(in: .login) == "fallback")
    }

    @Test func failedMigrationKeepsTheDataProtectionCopy() throws {
        let keychain = FakeKeychain()
        keychain.seed("from-team-build", in: .dataProtection)
        keychain.failWrites.withValue { $0 = [.login] }

        #expect(try macItem(keychain).read() == Data("from-team-build".utf8))
        #expect(keychain.text(in: .dataProtection) == "from-team-build")
        #expect(keychain.text(in: .login) == nil)

        keychain.failWrites.withValue { $0 = [] }
        #expect(try macItem(keychain).read() == Data("from-team-build".utf8))
        #expect(keychain.text(in: .login) == "from-team-build")
        #expect(keychain.text(in: .dataProtection) == nil)
    }

    @Test func adHocBuildWithoutDataProtectionAccessStillWorks() throws {
        let keychain = FakeKeychain(dataProtectionUnavailable: true)
        let item = macItem(keychain)

        #expect(try item.read() == nil)
        try item.write(Data("tokens".utf8))
        #expect(try item.read() == Data("tokens".utf8))
        try item.delete()
        #expect(keychain.text(in: .login) == nil)
    }

    @Test func failedWriteThrowsTheKeychainStatus() throws {
        let keychain = FakeKeychain()
        keychain.failWrites.withValue { $0 = [.login] }

        let error = #expect(throws: KeychainError.self) {
            try macItem(keychain).write(Data("tokens".utf8))
        }
        #expect(error == .status(KeychainError.authFailed))
        #expect(error?.errorDescription?.contains("-25293") == true)
    }

    @Test func writeRemovesACopyLeftInDataProtection() throws {
        let keychain = FakeKeychain()
        keychain.seed("stale", in: .dataProtection)

        try macItem(keychain).write(Data("fresh".utf8))

        #expect(keychain.text(in: .login) == "fresh")
        #expect(keychain.text(in: .dataProtection) == nil)
    }

    @Test func deleteRemovesEveryCopy() throws {
        let keychain = FakeKeychain()
        keychain.seed("a", in: .login)
        keychain.seed("b", in: .dataProtection)

        try macItem(keychain).delete()

        #expect(keychain.records.current.isEmpty)
    }

    @Test func iOSKeepsTheDataProtectionKeychain() throws {
        let keychain = FakeKeychain()
        let item = KeychainItem(service: "s", account: "a", label: "l", backend: keychain, layout: .iOS)

        try item.write(Data("tokens".utf8))

        #expect(keychain.text(account: "a", service: "s", in: .dataProtection) == "tokens")
        #expect(keychain.text(account: "a", service: "s", in: .login) == nil)
    }
}

struct KeychainTokenPersistenceTests {
    private let tokens = OAuthTokens(
        accessToken: "access-1",
        refreshToken: "refresh-1",
        expiresAt: Date(timeIntervalSince1970: 1_796_086_400)
    )

    @Test func savesUnderTheLinearServiceInTheLoginKeychain() throws {
        let keychain = FakeKeychain()
        let persistence = KeychainTokenPersistence(
            account: KeychainTokenPersistence.legacyAccount,
            backend: keychain,
            layout: .macOS
        )

        try persistence.save(tokens)

        #expect(persistence.service == "com.pmdroid.linui.linear-oauth")
        #expect(try persistence.load() == tokens)
        #expect(keychain.record(in: .login) != nil)
    }

    @Test func loadMigratesEveryLinearAccountNotOnlyTheDefaultOne() throws {
        let keychain = FakeKeychain()
        try keychain.seed(tokens.keychainData(), in: .dataProtection)
        keychain.seed("workspace-2-tokens", account: "workspace-2", in: .dataProtection)
        keychain.seed(
            "unrelated",
            account: "github",
            service: "com.pmdroid.linui.github-oauth",
            in: .dataProtection
        )
        let persistence = KeychainTokenPersistence(
            account: KeychainTokenPersistence.legacyAccount,
            backend: keychain,
            layout: .macOS
        )

        #expect(try persistence.load() == tokens)

        #expect(keychain.text(account: "workspace-2", in: .login) == "workspace-2-tokens")
        #expect(keychain.text(account: "workspace-2", in: .dataProtection) == nil)
        #expect(keychain.record(in: .dataProtection) == nil)
        #expect(try persistence.storedAccounts() == ["linear", "workspace-2"])
        // Another service is left alone.
        #expect(keychain.text(
            account: "github",
            service: "com.pmdroid.linui.github-oauth",
            in: .dataProtection
        )
            == "unrelated")
    }

    @Test func accountsUnderOneServiceAreSeparateItems() throws {
        let keychain = FakeKeychain()
        let first = KeychainTokenPersistence(account: "workspace-1", backend: keychain, layout: .macOS)
        let second = KeychainTokenPersistence(account: "workspace-2", backend: keychain, layout: .macOS)
        let other = OAuthTokens(
            accessToken: "access-2",
            refreshToken: "refresh-2",
            expiresAt: tokens.expiresAt
        )

        try first.save(tokens)
        try second.save(other)
        try first.delete()

        #expect(try first.load() == nil)
        #expect(try second.load() == other)
    }
}
