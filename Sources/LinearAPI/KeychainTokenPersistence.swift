import Foundation

/// Keeps one workspace's tokens as one generic-password item, in the login
/// keychain on macOS and the data protection keychain on iOS
/// (`KeychainLayout`). Access token, refresh token and expiry are encoded
/// together, so one write replaces all three at once.
///
/// Every Linear sign-in shares `defaultService`; `account` tells them apart.
/// Each workspace is its own account, named by the workspace id
/// (`KeychainTokenVault`). Builds before multi-workspace sign-in kept their
/// one grant under `legacyAccount`; `LinearWorkspaceGrants` moves it.
public struct KeychainTokenPersistence: TokenPersistence {
    public static let defaultService = "com.pmdroid.linui.linear-oauth"
    /// The one account older builds used for every sign-in. Never written
    /// for a new grant.
    public static let legacyAccount = "linear"
    public static let label = "LinUI Linear sign-in"

    public var account: String
    private let keychain: KeychainService

    public init(
        service: String = KeychainTokenPersistence.defaultService,
        account: String,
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

/// Every Linear sign-in on this device: one token item per workspace.
/// `LinearWorkspaceGrants` reads it at launch. The app uses
/// `KeychainTokenVault`; tests use an in-memory one.
public protocol LinearTokenVault: Sendable {
    /// The accounts with a stored item: workspace ids, plus
    /// `KeychainTokenPersistence.legacyAccount` while an older build's item
    /// waits to be moved.
    func storedAccounts() throws -> [String]
    /// The item for one account. Nothing is read or written yet.
    func persistence(account: String) -> any TokenPersistence
}

/// The Linear items under `KeychainTokenPersistence.defaultService`, one
/// account per workspace id.
public struct KeychainTokenVault: LinearTokenVault {
    public var service: String
    private let backend: any KeychainBackend
    private let layout: KeychainLayout

    public init(
        service: String = KeychainTokenPersistence.defaultService,
        backend: any KeychainBackend,
        layout: KeychainLayout = .current
    ) {
        self.service = service
        self.backend = backend
        self.layout = layout
    }

    public func storedAccounts() throws -> [String] {
        try KeychainService(
            service: service,
            label: KeychainTokenPersistence.label,
            backend: backend,
            layout: layout
        ).accounts()
    }

    public func persistence(account: String) -> any TokenPersistence {
        KeychainTokenPersistence(service: service, account: account, backend: backend, layout: layout)
    }
}

#if canImport(Security)
    public extension KeychainTokenPersistence {
        /// One account's tokens in the system Keychain.
        init(service: String = KeychainTokenPersistence.defaultService, account: String) {
            self.init(service: service, account: account, backend: SystemKeychain())
        }
    }

    public extension KeychainTokenVault {
        /// The Linear items in the system Keychain.
        init(service: String = KeychainTokenPersistence.defaultService) {
            self.init(service: service, backend: SystemKeychain())
        }
    }
#endif
