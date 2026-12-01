import Foundation
import LinearAPI

/// Keeps the GitHub credential in its own Keychain item, next to the Linear
/// tokens (`com.pmdroid.linui.linear-oauth`) and in the same keychain: the
/// login keychain on macOS, the data protection keychain on iOS. Signing
/// out of one service leaves the other item alone.
public struct KeychainGitHubCredentialPersistence: GitHubCredentialPersistence {
    public static let defaultService = "com.pmdroid.linui.github-oauth"
    public static let defaultAccount = "github"
    public static let label = "LinUI GitHub sign-in"

    private let item: KeychainItem

    public init(
        service: String = KeychainGitHubCredentialPersistence.defaultService,
        account: String = KeychainGitHubCredentialPersistence.defaultAccount,
        backend: any KeychainBackend,
        layout: KeychainLayout = .current
    ) {
        item = KeychainItem(
            service: service,
            account: account,
            label: Self.label,
            backend: backend,
            layout: layout
        )
    }

    public var service: String {
        item.service
    }

    public var account: String {
        item.account
    }

    /// Reads the credential, moving it out of a legacy location first.
    public func load() throws -> GitHubCredential? {
        try item.read().map { try GitHubCredential(keychainData: $0) }
    }

    public func save(_ credential: GitHubCredential) throws {
        try item.write(credential.keychainData())
    }

    public func delete() throws {
        try item.delete()
    }
}

#if canImport(Security)
    public extension KeychainGitHubCredentialPersistence {
        /// The credential in the system Keychain.
        init(
            service: String = KeychainGitHubCredentialPersistence.defaultService,
            account: String = KeychainGitHubCredentialPersistence.defaultAccount
        ) {
            self.init(service: service, account: account, backend: SystemKeychain())
        }
    }
#endif
