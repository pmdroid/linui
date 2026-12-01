#if canImport(Security)
    import Foundation

    /// Keeps the tokens as one generic-password item in the data protection
    /// keychain. Access token, refresh token and expiry are encoded together,
    /// so one `SecItemUpdate` or `SecItemAdd` replaces all three at once.
    public struct KeychainTokenPersistence: TokenPersistence {
        public static let defaultService = "com.pmdroid.linui.linear-oauth"

        public var service: String
        public var account: String

        public init(service: String = KeychainTokenPersistence.defaultService, account: String = "linear") {
            self.service = service
            self.account = account
        }

        public func load() throws -> OAuthTokens? {
            try item.read().map { try OAuthTokens(keychainData: $0) }
        }

        public func save(_ tokens: OAuthTokens) throws {
            try item.write(tokens.keychainData())
        }

        public func delete() throws {
            try item.delete()
        }

        private var item: KeychainItem {
            KeychainItem(service: service, account: account, label: "LinUI Linear sign-in")
        }
    }
#endif
