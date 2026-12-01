import Foundation
@testable import LinearAPI
import Testing

/// The Keychain as `KeychainItem` sees it: records per location, service and
/// account. It can fail writes, refuse reads like a Deny in the keychain
/// prompt, and act like a Mac build without LinUI's keychain access group
/// that gets `errSecMissingEntitlement` from the data protection keychain.
/// `secretReads` lists every read that returned an item, each one a read
/// that can show the keychain prompt in the login keychain.
final class FakeKeychain: KeychainBackend {
    struct Key: Hashable {
        var location: KeychainLocation
        var service: String
        var account: String
    }

    let records = Locked<[Key: KeychainRecord]>([:])
    let labels = Locked<[Key: String]>([:])
    let failWrites = Locked<Set<KeychainLocation>>([])
    let deniedReads = Locked<Set<Key>>([])
    let secretReads = Locked<[Key]>([])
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
        let key = Key(location: location, service: service, account: account)
        if deniedReads.current.contains(key) {
            throw KeychainError.status(KeychainError.userCanceled)
        }
        let record = records.current[key]
        if record != nil {
            secretReads.withValue { $0.append(key) }
        }
        return record
    }

    /// The combined sign-in item in `location`, decoded.
    func signIns(in location: KeychainLocation) throws -> StoredSignIns? {
        try records.current[Key(
            location: location,
            service: KeychainCredentials.defaultService,
            account: KeychainCredentials.account
        )].map { try JSONDecoder().decode(StoredSignIns.self, from: $0.data) }
    }

    /// The per-account items older builds wrote, in `location`.
    func legacyAccounts(in location: KeychainLocation) -> [String] {
        records.current.keys
            .filter { $0.location == location && $0.service != KeychainCredentials.defaultService }
            .map { "\($0.service)/\($0.account)" }
            .sorted()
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
        label: "LinUI test item",
        backend: keychain,
        layout: .macOS
    )
}

private let earlier = Date(timeIntervalSince1970: 1_700_000_000)
private let later = Date(timeIntervalSince1970: 1_800_000_000)

struct KeychainItemTests {
    @Test func macOSWritesAndReadsTheDataProtectionKeychain() throws {
        let keychain = FakeKeychain()
        let item = macItem(keychain)

        #expect(try item.write(Data("tokens-1".utf8)) == .dataProtection)

        #expect(keychain.text(in: .dataProtection) == "tokens-1")
        #expect(keychain.text(in: .login) == nil)
        #expect(keychain.labels.current.values.first == "LinUI test item")
        #expect(try item.read() == Data("tokens-1".utf8))
    }

    @Test func readWithNoItemAnywhereIsNil() throws {
        #expect(try macItem(FakeKeychain()).read() == nil)
    }

    @Test func loginItemMovesToTheDataProtectionKeychainOnRead() throws {
        let keychain = FakeKeychain()
        keychain.seed("from-login", in: .login)

        let found = try macItem(keychain).readLocated()

        #expect(found?.data == Data("from-login".utf8))
        #expect(found?.location == .dataProtection)
        #expect(keychain.text(in: .dataProtection) == "from-login")
        #expect(keychain.text(in: .login) == nil)
    }

    @Test func newerLoginCopyReplacesAnOlderDataProtectionItem() throws {
        let keychain = FakeKeychain()
        keychain.seed("old", in: .dataProtection, modified: earlier)
        keychain.seed("newer", in: .login, modified: later)

        #expect(try macItem(keychain).read() == Data("newer".utf8))
        #expect(keychain.text(in: .dataProtection) == "newer")
        #expect(keychain.text(in: .login) == nil)
    }

    @Test func newerDataProtectionItemWinsAndTheStaleLoginCopyIsDeleted() throws {
        let keychain = FakeKeychain()
        keychain.seed("current", in: .dataProtection, modified: later)
        keychain.seed("stale", in: .login, modified: earlier)

        #expect(try macItem(keychain).read() == Data("current".utf8))
        #expect(keychain.text(in: .dataProtection) == "current")
        #expect(keychain.text(in: .login) == nil)
    }

    @Test func failedMigrationKeepsTheLoginCopy() throws {
        let keychain = FakeKeychain()
        keychain.seed("from-login", in: .login)
        keychain.failWrites.withValue { $0 = [.dataProtection] }

        let found = try macItem(keychain).readLocated()
        #expect(found?.data == Data("from-login".utf8))
        #expect(found?.location == .login)
        #expect(keychain.text(in: .login) == "from-login")
        #expect(keychain.text(in: .dataProtection) == nil)

        keychain.failWrites.withValue { $0 = [] }
        #expect(try macItem(keychain).read() == Data("from-login".utf8))
        #expect(keychain.text(in: .dataProtection) == "from-login")
        #expect(keychain.text(in: .login) == nil)
    }

    @Test func buildWithoutTheAccessGroupUsesTheLoginKeychainAndDeletesNothing() throws {
        let keychain = FakeKeychain(dataProtectionUnavailable: true)
        keychain.seed("signed-in", account: "other", in: .login)
        let item = macItem(keychain)

        #expect(try item.read() == nil)
        #expect(try item.write(Data("tokens".utf8)) == .login)
        #expect(try item.readLocated()?.location == .login)
        #expect(try item.read() == Data("tokens".utf8))
        #expect(try macItem(keychain, account: "other").read() == Data("signed-in".utf8))
        #expect(keychain.text(account: "other", in: .login) == "signed-in")
        try item.delete()
        #expect(keychain.text(in: .login) == nil)
    }

    @Test func loginOnlyItemFromTheOldFallbackIsRewrittenWithTheCurrentAccessList() throws {
        let keychain = FakeKeychain(dataProtectionUnavailable: true)
        keychain.seed("fallback", in: .login, isCurrentLayout: false)

        #expect(try macItem(keychain).read() == Data("fallback".utf8))
        #expect(keychain.record(in: .login)?.isCurrentLayout == true)
        #expect(keychain.text(in: .login) == "fallback")
    }

    @Test func failedWriteThrowsTheKeychainStatus() throws {
        let keychain = FakeKeychain()
        keychain.failWrites.withValue { $0 = [.dataProtection] }

        let error = #expect(throws: KeychainError.self) {
            try macItem(keychain).write(Data("tokens".utf8))
        }
        #expect(error == .status(KeychainError.authFailed))
        #expect(error?.errorDescription?.contains("-25293") == true)
    }

    @Test func writeRemovesACopyLeftInTheLoginKeychain() throws {
        let keychain = FakeKeychain()
        keychain.seed("stale", in: .login)

        try macItem(keychain).write(Data("fresh".utf8))

        #expect(keychain.text(in: .dataProtection) == "fresh")
        #expect(keychain.text(in: .login) == nil)
    }

    @Test func deleteRemovesEveryCopy() throws {
        let keychain = FakeKeychain()
        keychain.seed("a", in: .login)
        keychain.seed("b", in: .dataProtection)

        try macItem(keychain).delete()

        #expect(keychain.records.current.isEmpty)
    }

    @Test func iOSKeepsTheDataProtectionKeychainWithoutAFallback() throws {
        let keychain = FakeKeychain()
        let item = KeychainItem(service: "s", account: "a", label: "l", backend: keychain, layout: .iOS)

        try item.write(Data("tokens".utf8))

        #expect(keychain.text(account: "a", service: "s", in: .dataProtection) == "tokens")
        #expect(keychain.text(account: "a", service: "s", in: .login) == nil)
        let unentitled = KeychainItem(
            service: "s",
            account: "a",
            label: "l",
            backend: FakeKeychain(dataProtectionUnavailable: true),
            layout: .iOS
        )
        #expect(throws: KeychainError.status(KeychainError.missingEntitlement)) {
            try unentitled.read()
        }
    }
}
