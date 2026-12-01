#if canImport(Security)
    import Foundation
    import Security

    public enum KeychainError: Error, Equatable, Sendable {
        /// A Security framework status. `-34018` (`errSecMissingEntitlement`)
        /// means the app isn't signed with a team ID, which the data
        /// protection keychain requires.
        case status(OSStatus)
        case unexpectedData
    }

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
            var query = itemQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            switch status {
            case errSecSuccess:
                guard let data = result as? Data else {
                    throw KeychainError.unexpectedData
                }
                return try OAuthTokens(keychainData: data)
            case errSecItemNotFound:
                return nil
            default:
                throw KeychainError.status(status)
            }
        }

        public func save(_ tokens: OAuthTokens) throws {
            let attributes: [String: Any] = try [
                kSecValueData as String: tokens.keychainData(),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let status = SecItemUpdate(itemQuery as CFDictionary, attributes as CFDictionary)
            switch status {
            case errSecSuccess:
                return
            case errSecItemNotFound:
                var item = itemQuery
                item.merge(attributes) { _, new in new }
                item[kSecAttrLabel as String] = "LinUI Linear sign-in"
                let added = SecItemAdd(item as CFDictionary, nil)
                guard added == errSecSuccess else {
                    throw KeychainError.status(added)
                }
            default:
                throw KeychainError.status(status)
            }
        }

        public func delete() throws {
            let status = SecItemDelete(itemQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError.status(status)
            }
        }

        private var itemQuery: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecUseDataProtectionKeychain as String: true,
            ]
        }
    }
#endif
