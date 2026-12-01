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
    /// only on this Mac after first unlock (the login keychain for unsigned
    /// development builds on macOS).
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
            try withKeychain { keychain in
                var query = itemQuery(keychain)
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
        }

        /// Replaces the item's bytes in one `SecItemUpdate`, or adds the item.
        public func write(_ data: Data) throws {
            try withKeychain { keychain in
                var attributes: [String: Any] = [kSecValueData as String: data]
                if keychain == .dataProtection {
                    attributes[kSecAttrAccessible as String] =
                        kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                }
                let query = itemQuery(keychain)
                let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
                switch status {
                case errSecSuccess:
                    return
                case errSecItemNotFound:
                    var item = query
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
        }

        /// Removes the item. Succeeds when there is nothing to remove.
        public func delete() throws {
            try withKeychain { keychain in
                let status = SecItemDelete(itemQuery(keychain) as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else {
                    throw KeychainError.status(status)
                }
            }
        }

        private enum Keychain {
            case dataProtection
            /// The macOS login keychain.
            case file
        }

        /// Runs `body` against the data protection keychain. A Mac build
        /// without a team ID (`mise run build` and SwiftPM builds are signed
        /// ad hoc) gets `errSecMissingEntitlement` there, so on macOS it falls
        /// back to the login keychain, which works for any signed app. Its
        /// access list is tied to the app's signature, so macOS asks before a
        /// rebuilt app reads the item. Signed release builds never fall back.
        private func withKeychain<Value>(_ body: (Keychain) throws -> Value) throws -> Value {
            do {
                return try body(.dataProtection)
            } catch KeychainError.status(errSecMissingEntitlement) {
                #if os(macOS)
                    return try body(.file)
                #else
                    throw KeychainError.status(errSecMissingEntitlement)
                #endif
            }
        }

        private func itemQuery(_ keychain: Keychain) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecUseDataProtectionKeychain as String: keychain == .dataProtection,
            ]
        }
    }
#endif
