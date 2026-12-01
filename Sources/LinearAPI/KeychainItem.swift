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

    extension KeychainError: LocalizedError {
        public var errorDescription: String? {
            switch self {
            case .status(errSecMissingEntitlement):
                "This build isn't signed with a team ID, which the Keychain needs (error -34018)."
            case let .status(status):
                "Keychain error \(status)."
            case .unexpectedData:
                "The Keychain returned unexpected data."
            }
        }
    }

    /// One generic-password item in the data protection keychain, readable
    /// only on this Mac after first unlock.
    ///
    /// The Linear and GitHub sign-ins each keep one item, side by side under
    /// different service names.
    public struct KeychainItem: Sendable {
        public var service: String
        public var account: String
        /// Shown as the item name in Keychain Access.
        public var label: String

        public init(service: String, account: String, label: String) {
            self.service = service
            self.account = account
            self.label = label
        }

        /// The stored bytes, or nil when there is no item.
        public func read() throws -> Data? {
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
                return data
            case errSecItemNotFound:
                return nil
            default:
                throw KeychainError.status(status)
            }
        }

        /// Replaces the item's bytes in one `SecItemUpdate`, or adds the item.
        public func write(_ data: Data) throws {
            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let status = SecItemUpdate(itemQuery as CFDictionary, attributes as CFDictionary)
            switch status {
            case errSecSuccess:
                return
            case errSecItemNotFound:
                var item = itemQuery
                item.merge(attributes) { _, new in new }
                item[kSecAttrLabel as String] = label
                let added = SecItemAdd(item as CFDictionary, nil)
                guard added == errSecSuccess else {
                    throw KeychainError.status(added)
                }
            default:
                throw KeychainError.status(status)
            }
        }

        /// Removes the item. Succeeds when there is nothing to remove.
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
