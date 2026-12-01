#if canImport(Security)
    import Foundation
    import Security

    /// The Security framework behind `KeychainItem`.
    ///
    /// Data protection items (macOS builds with LinUI's keychain access
    /// group, and iOS) have no per-app access list, so reading them never
    /// shows the keychain password prompt. They stay readable after first
    /// unlock on this device only, and live in the build's default access
    /// group, `W363QN58YY.com.pmdroid.linui` on macOS. A build without the
    /// entitlement gets `errSecMissingEntitlement` (-34018).
    ///
    /// Login keychain items (macOS builds without the access group) get an
    /// access list:
    /// - A team-signed build trusts its own designated requirement (bundle
    ///   ID and team), which stays the same across builds, so Always Allow
    ///   lasts.
    /// - An ad-hoc build (`codesign --sign -`) has no stable requirement:
    ///   its only identity is the code hash, which every rebuild changes. Its
    ///   items let any app decrypt them, like `security add-generic-password
    ///   -A`, but macOS still ties them to the writing binary through the
    ///   item's partition list, so the next ad-hoc build is asked again.
    ///   `KeychainCredentials` keeps that to one prompt per launch.
    public struct SystemKeychain: KeychainBackend {
        /// Stored in `kSecAttrGeneric` on login items written with the
        /// current access list. Items without it are from older builds.
        static let layoutMarker = Data("linui.keychain-layout.2".utf8)

        public init() {}

        public func read(
            service: String,
            account: String,
            in location: KeychainLocation
        ) throws -> KeychainRecord? {
            var query = Self.query(service: service, account: account, in: location)
            query[kSecReturnData as String] = true
            query[kSecReturnAttributes as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            switch status {
            case errSecSuccess:
                guard let attributes = result as? [String: Any],
                      let data = attributes[kSecValueData as String] as? Data
                else {
                    throw KeychainError.unexpectedData
                }
                return KeychainRecord(
                    data: data,
                    modified: attributes[kSecAttrModificationDate as String] as? Date,
                    isCurrentLayout: location == .dataProtection || Self.hasMarker(attributes)
                )
            case errSecItemNotFound:
                return nil
            default:
                throw KeychainError.status(status)
            }
        }

        public func write(
            _ data: Data,
            service: String,
            account: String,
            label: String,
            in location: KeychainLocation
        ) throws {
            switch location {
            case .login:
                try writeLogin(data, service: service, account: account, label: label)
            case .dataProtection:
                try writeDataProtection(data, service: service, account: account, label: label)
            }
        }

        public func delete(service: String, account: String, in location: KeychainLocation) throws {
            let status = SecItemDelete(Self.query(
                service: service,
                account: account,
                in: location
            ) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError.status(status)
            }
        }

        public func accounts(service: String, in location: KeychainLocation) throws -> [String] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecUseDataProtectionKeychain as String: location == .dataProtection,
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll,
            ]
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            switch status {
            case errSecSuccess:
                let items = result as? [[String: Any]] ?? []
                return items.compactMap { $0[kSecAttrAccount as String] as? String }
            case errSecItemNotFound:
                return []
            default:
                throw KeychainError.status(status)
            }
        }

        // MARK: - Login keychain

        /// Updates an item that already has the current access list in one
        /// `SecItemUpdate`. An older item is replaced, because its access
        /// list can't be changed in place; a new one is added.
        private func writeLogin(_ data: Data, service: String, account: String, label: String) throws {
            let query = Self.query(service: service, account: account, in: .login)
            switch try loginItemIsCurrent(query) {
            case true?:
                let attributes: [String: Any] = [
                    kSecValueData as String: data,
                    kSecAttrLabel as String: label,
                ]
                let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
                switch status {
                case errSecSuccess:
                    return
                case errSecItemNotFound:
                    try addLogin(data, query: query, label: label)
                default:
                    throw KeychainError.status(status)
                }
            case false?:
                let deleted = SecItemDelete(query as CFDictionary)
                guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
                    throw KeychainError.status(deleted)
                }
                try addLogin(data, query: query, label: label)
            case nil:
                try addLogin(data, query: query, label: label)
            }
        }

        private func addLogin(_ data: Data, query: [String: Any], label: String) throws {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = label
            item[kSecAttrGeneric as String] = Self.layoutMarker
            #if os(macOS)
                let maker: any LoginAccessMaking = LoginAccess()
                try item.merge(maker.accessAttributes(label: label)) { _, new in new }
            #endif
            let status = SecItemAdd(item as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw KeychainError.status(status)
            }
        }

        /// Whether the login item exists and has the current access list.
        /// Reads attributes only, which doesn't need the item's access list.
        private func loginItemIsCurrent(_ query: [String: Any]) throws -> Bool? {
            var lookup = query
            lookup[kSecReturnAttributes as String] = true
            lookup[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(lookup as CFDictionary, &result)
            switch status {
            case errSecSuccess:
                guard let attributes = result as? [String: Any] else {
                    throw KeychainError.unexpectedData
                }
                return Self.hasMarker(attributes)
            case errSecItemNotFound:
                return nil
            default:
                throw KeychainError.status(status)
            }
        }

        // MARK: - Data protection keychain

        private func writeDataProtection(
            _ data: Data,
            service: String,
            account: String,
            label: String
        ) throws {
            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let query = Self.query(service: service, account: account, in: .dataProtection)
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

        // MARK: - Helpers

        private static func query(
            service: String,
            account: String,
            in location: KeychainLocation
        ) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecUseDataProtectionKeychain as String: location == .dataProtection,
            ]
        }

        private static func hasMarker(_ attributes: [String: Any]) -> Bool {
            (attributes[kSecAttrGeneric as String] as? Data) == layoutMarker
        }
    }

    #if os(macOS)
        /// Hides the deprecated `SecAccess` calls behind a protocol, so
        /// callers don't inherit their deprecation warnings. The file-based
        /// keychain has no replacement API for access lists.
        private protocol LoginAccessMaking {
            func accessAttributes(label: String) throws -> [String: Any]
        }

        private struct LoginAccess: LoginAccessMaking {
            /// Whether this process is signed with a team ID, which gives it
            /// a designated requirement that survives rebuilds.
            static let hasTeamSignature: Bool = {
                var code: SecCode?
                guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else {
                    return false
                }
                var staticCode: SecStaticCode?
                guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess,
                      let staticCode
                else {
                    return false
                }
                var info: CFDictionary?
                let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
                guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
                      let info = info as? [String: Any]
                else {
                    return false
                }
                return info[kSecCodeInfoTeamIdentifier as String] is String
            }()

            @available(
                macOS,
                deprecated: 10.10,
                message: "SecAccess has no replacement for login keychain items"
            )
            func accessAttributes(label: String) throws -> [String: Any] {
                var access: SecAccess?
                if Self.hasTeamSignature {
                    // A nil list trusts the calling app by its designated
                    // requirement.
                    let status = SecAccessCreate(label as CFString, nil, &access)
                    guard status == errSecSuccess, let access else {
                        throw KeychainError.status(status)
                    }
                    return [kSecAttrAccess as String: access]
                }
                let status = SecAccessCreate(label as CFString, [] as CFArray, &access)
                guard status == errSecSuccess, let access else {
                    throw KeychainError.status(status)
                }
                // A nil application list on the decrypt entries lets any app
                // read the item without a prompt, including the next ad-hoc
                // build of LinUI.
                let decrypt = SecAccessCopyMatchingACLList(access, kSecACLAuthorizationDecrypt)
                let entries = decrypt as? [SecACL] ?? []
                for entry in entries {
                    let updated = SecACLSetContents(entry, nil, label as CFString, [])
                    guard updated == errSecSuccess else {
                        throw KeychainError.status(updated)
                    }
                }
                return [kSecAttrAccess as String: access]
            }
        }
    #endif

    public extension KeychainItem {
        /// An item in the system Keychain.
        init(service: String, account: String, label: String) {
            self.init(service: service, account: account, label: label, backend: SystemKeychain())
        }
    }
#endif
