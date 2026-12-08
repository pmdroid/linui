import Foundation

/// Keeps one workspace's tokens in the combined sign-in item
/// (`KeychainCredentials`), under `defaultService` and the workspace id.
/// Access token, refresh token and expiry are encoded together, so one
/// write replaces all three at once.
///
/// Builds before the combined item kept each workspace as its own
/// generic-password item under `defaultService`, and builds before
/// multi-workspace sign-in kept their one grant under `legacyAccount`;
/// `KeychainCredentials` folds those in and `LinearWorkspaceGrants` moves the
/// `legacyAccount` grant to its workspace.
public struct KeychainTokenPersistence: TokenPersistence {
    public static let defaultService = "com.pmdroid.linui.linear-oauth"
    /// The one account older builds used for every sign-in. Never written
    /// for a new grant.
    public static let legacyAccount = "linear"

    public var service: String
    public var account: String
    private let credentials: KeychainCredentials

    public init(
        service: String = KeychainTokenPersistence.defaultService,
        account: String,
        credentials: KeychainCredentials
    ) {
        self.service = service
        self.account = account
        self.credentials = credentials
    }

    /// One account in its own `KeychainCredentials`, for tests.
    public init(
        service: String = KeychainTokenPersistence.defaultService,
        account: String,
        backend: any KeychainBackend,
        layout: KeychainLayout = .current
    ) {
        self.init(
            service: service,
            account: account,
            credentials: KeychainCredentials(backend: backend, layout: layout)
        )
    }

    /// Every Linear account stored under the service.
    public func storedAccounts() throws -> [String] {
        try credentials.accounts(service: service)
    }

    /// This account's tokens in the combined item.
    public func load() throws -> OAuthTokens? {
        try credentials.read(service: service, account: account).map { try OAuthTokens(keychainData: $0) }
    }

    public func save(_ tokens: OAuthTokens) throws {
        try credentials.write(tokens.keychainData(), service: service, account: account)
    }

    var isSharedAcrossProcesses: Bool {
        credentials.isSharedAcrossProcesses
    }

    func loadLatest() throws -> OAuthTokens? {
        try credentials.readLatest(service: service, account: account)
            .map { try OAuthTokens(keychainData: $0) }
    }

    func update(_ tokens: OAuthTokens?, replacing expected: OAuthTokens) throws -> OAuthTokens? {
        try credentials.update(tokens, replacing: expected, service: service, account: account)
    }

    public func delete() throws {
        try credentials.delete(service: service, account: account)
    }
}

/// Every Linear sign-in on this device: one token entry per workspace.
/// `LinearWorkspaceGrants` reads it at launch. The app uses
/// `KeychainTokenVault`; tests use an in-memory one.
public protocol LinearTokenVault: Sendable {
    /// The accounts with stored tokens: workspace ids, plus
    /// `KeychainTokenPersistence.legacyAccount` while an older build's grant
    /// waits to be moved.
    func storedAccounts() throws -> [String]
    /// The entry for one account. Nothing is read or written yet.
    func persistence(account: String) -> any TokenPersistence
}

/// The Linear entries under `KeychainTokenPersistence.defaultService` in the
/// combined sign-in item, one account per workspace id. Every persistence
/// it hands out shares its `KeychainCredentials`, so restoring several
/// workspaces reads the Keychain once.
public struct KeychainTokenVault: LinearTokenVault {
    public var service: String
    private let credentials: KeychainCredentials

    public init(
        service: String = KeychainTokenPersistence.defaultService,
        credentials: KeychainCredentials
    ) {
        self.service = service
        self.credentials = credentials
    }

    /// A vault with its own `KeychainCredentials`, for tests.
    public init(
        service: String = KeychainTokenPersistence.defaultService,
        backend: any KeychainBackend,
        layout: KeychainLayout = .current
    ) {
        self.init(service: service, credentials: KeychainCredentials(backend: backend, layout: layout))
    }

    public func storedAccounts() throws -> [String] {
        try credentials.accounts(service: service)
    }

    public func persistence(account: String) -> any TokenPersistence {
        KeychainTokenPersistence(service: service, account: account, credentials: credentials)
    }
}

#if canImport(Security)
    public extension KeychainTokenPersistence {
        /// One account's tokens in the system Keychain.
        init(service: String = KeychainTokenPersistence.defaultService, account: String) {
            self.init(service: service, account: account, credentials: .system)
        }
    }

    public extension KeychainTokenVault {
        /// The Linear entries in the system Keychain's combined item.
        init(service: String = KeychainTokenPersistence.defaultService) {
            self.init(service: service, credentials: .system)
        }
    }
#endif
