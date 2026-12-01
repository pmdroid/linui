import Foundation

/// Keeps the tokens as one generic-password item, in the login keychain on
/// macOS and the data protection keychain on iOS (`KeychainLayout`). Access
/// token, refresh token and expiry are encoded together, so one write
/// replaces all three at once.
///
/// Every Linear sign-in shares `defaultService`; `account` tells them apart,
/// so a second workspace is a second account under the same service.
public struct KeychainTokenPersistence: TokenPersistence {
    public static let defaultService = "com.pmdroid.linui.linear-oauth"
    public static let defaultAccount = "linear"
    public static let label = "LinUI Linear sign-in"

    public var account: String
    private let keychain: KeychainService

    public init(
        service: String = KeychainTokenPersistence.defaultService,
        account: String = KeychainTokenPersistence.defaultAccount,
        backend: any KeychainBackend,
        layout: KeychainLayout = .current
    ) {
        self.account = account
        keychain = KeychainService(service: service, label: Self.label, backend: backend, layout: layout)
    }

    public var service: String {
        keychain.service
    }

    /// Every Linear account stored under the service, including ones still
    /// in a legacy location.
    public func storedAccounts() throws -> [String] {
        try keychain.accounts()
    }

    /// Moves every Linear item left by an older build into the current
    /// layout, then reads this account.
    public func load() throws -> OAuthTokens? {
        keychain.migrateLegacyItems()
        return try item.read().map { try OAuthTokens(keychainData: $0) }
    }

    public func save(_ tokens: OAuthTokens) throws {
        try item.write(tokens.keychainData())
    }

    public func delete() throws {
        try item.delete()
    }

    private var item: KeychainItem {
        keychain.item(account: account)
    }
}

#if canImport(Security)
    public extension KeychainTokenPersistence {
        /// The tokens in the system Keychain.
        init(
            service: String = KeychainTokenPersistence.defaultService,
            account: String = KeychainTokenPersistence.defaultAccount
        ) {
            self.init(service: service, account: account, backend: SystemKeychain())
        }
    }
#endif
