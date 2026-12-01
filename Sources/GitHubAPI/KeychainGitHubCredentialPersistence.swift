#if canImport(Security)
    import Foundation
    import LinearAPI

    /// Keeps the GitHub credential in its own Keychain item, next to the
    /// Linear tokens (`com.pmdroid.linui.linear-oauth`). Signing out of one
    /// service leaves the other item alone.
    public struct KeychainGitHubCredentialPersistence: GitHubCredentialPersistence {
        public static let defaultService = "com.pmdroid.linui.github-oauth"

        public var service: String
        public var account: String

        public init(
            service: String = KeychainGitHubCredentialPersistence.defaultService,
            account: String = "github"
        ) {
            self.service = service
            self.account = account
        }

        public func load() throws -> GitHubCredential? {
            try item.read().map { try GitHubCredential(keychainData: $0) }
        }

        public func save(_ credential: GitHubCredential) throws {
            try item.write(credential.keychainData())
        }

        public func delete() throws {
            try item.delete()
        }

        private var item: KeychainItem {
            KeychainItem(service: service, account: account, label: "LinUI GitHub sign-in")
        }
    }
#endif
