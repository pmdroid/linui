import Foundation
import LinearAPI

/// Keeps the GitHub credential in the combined sign-in item
/// (`KeychainCredentials`) next to the Linear tokens, under its own service
/// and account. Signing out of one service leaves the other entry alone.
/// Builds before the combined item kept it as its own generic-password item
/// under `defaultService`; `KeychainCredentials` folds that in.
public struct KeychainGitHubCredentialPersistence: GitHubCredentialPersistence {
    public static let defaultService = "com.pmdroid.linui.github-oauth"
    public static let defaultAccount = "github"

    public var service: String
    public var account: String
    private let credentials: KeychainCredentials

    public init(
        service: String = KeychainGitHubCredentialPersistence.defaultService,
        account: String = KeychainGitHubCredentialPersistence.defaultAccount,
        credentials: KeychainCredentials
    ) {
        self.service = service
        self.account = account
        self.credentials = credentials
    }

    /// The credential in its own `KeychainCredentials`, for tests.
    public init(
        service: String = KeychainGitHubCredentialPersistence.defaultService,
        account: String = KeychainGitHubCredentialPersistence.defaultAccount,
        backend: any KeychainBackend,
        layout: KeychainLayout = .current
    ) {
        self.init(
            service: service,
            account: account,
            credentials: KeychainCredentials(backend: backend, layout: layout)
        )
    }

    /// The credential. The first Keychain read of a launch reads every
    /// sign-in; later ones come from memory.
    public func load() throws -> GitHubCredential? {
        try credentials.read(service: service, account: account)
            .map { try GitHubCredential(keychainData: $0) }
    }

    public func save(_ credential: GitHubCredential) throws {
        try credentials.write(credential.keychainData(), service: service, account: account)
    }

    public func delete() throws {
        try credentials.delete(service: service, account: account)
    }
}

#if canImport(Security)
    public extension KeychainGitHubCredentialPersistence {
        /// The credential in the system Keychain's combined item, shared
        /// with the Linear tokens.
        init(
            service: String = KeychainGitHubCredentialPersistence.defaultService,
            account: String = KeychainGitHubCredentialPersistence.defaultAccount
        ) {
            self.init(service: service, account: account, credentials: .system)
        }
    }
#endif
