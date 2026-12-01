import Foundation

/// Which macOS keychain an item lives in.
public enum KeychainLocation: String, Sendable, CaseIterable {
    /// The file-based login keychain (`login` in Keychain Access).
    case login
    /// The data protection keychain (Local Items / iCloud in Keychain
    /// Access). It needs a team-signed app, and on iOS it is the only one.
    case dataProtection
}

/// Where items are written, and where older builds may have left them.
public struct KeychainLayout: Equatable, Sendable {
    /// Where reads look first and every write goes.
    public var primary: KeychainLocation
    /// Checked on read when `primary` has no item, or an older one. A found
    /// item is copied to `primary` and then deleted here.
    public var legacy: [KeychainLocation]

    public init(primary: KeychainLocation, legacy: [KeychainLocation]) {
        self.primary = primary
        self.legacy = legacy
    }

    /// macOS: the login keychain, so ad-hoc signed `mise run build` builds
    /// can read it and the items show under login in Keychain Access. Items
    /// from builds that used the data protection keychain move over.
    public static let macOS = KeychainLayout(primary: .login, legacy: [.dataProtection])
    /// iOS has only the data protection keychain.
    public static let iOS = KeychainLayout(primary: .dataProtection, legacy: [])

    public static var current: KeychainLayout {
        #if os(macOS)
            .macOS
        #else
            .iOS
        #endif
    }
}

/// One stored generic password as the backend returns it.
public struct KeychainRecord: Equatable, Sendable {
    public var data: Data
    /// The item's modification date, when the keychain reports one. Decides
    /// which copy wins when the same account exists in two keychains.
    public var modified: Date?
    /// False for a login keychain item written before LinUI set an access
    /// list that survives rebuilds. Such an item is rewritten on read.
    public var isCurrentLayout: Bool

    public init(data: Data, modified: Date? = nil, isCurrentLayout: Bool = true) {
        self.data = data
        self.modified = modified
        self.isCurrentLayout = isCurrentLayout
    }
}

/// The Keychain calls `KeychainItem` needs. `SystemKeychain` talks to the
/// Security framework; tests use an in-memory fake.
public protocol KeychainBackend: Sendable {
    /// The item, or nil when there is none.
    func read(service: String, account: String, in location: KeychainLocation) throws -> KeychainRecord?
    /// Adds the item or replaces its bytes. In the login keychain the item
    /// gets an access list that later builds of LinUI can read.
    func write(
        _ data: Data,
        service: String,
        account: String,
        label: String,
        in location: KeychainLocation
    ) throws
    /// Removes the item. Succeeds when there is nothing to remove.
    func delete(service: String, account: String, in location: KeychainLocation) throws
    /// Every account stored under `service`, without reading their secrets.
    func accounts(service: String, in location: KeychainLocation) throws -> [String]
}

public enum KeychainError: Error, Equatable, Sendable {
    /// A Security framework status (`OSStatus`).
    case status(Int32)
    case unexpectedData

    /// `errSecMissingEntitlement`: the data protection keychain needs a
    /// team-signed app.
    public static let missingEntitlement: Int32 = -34018
    /// `errSecInteractionNotAllowed`: the keychain is locked or a prompt
    /// can't be shown.
    public static let interactionNotAllowed: Int32 = -25308
    /// `errSecUserCanceled`: the user chose Deny in the Keychain prompt.
    public static let userCanceled: Int32 = -128
    /// `errSecAuthFailed`.
    public static let authFailed: Int32 = -25293

    /// True when the data protection keychain can't be used by this build,
    /// which on macOS means there is nothing there to migrate.
    var isMissingEntitlement: Bool {
        self == .status(Self.missingEntitlement)
    }
}

extension KeychainError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .status(Self.missingEntitlement):
            "This build isn't signed with a team ID, which the data protection keychain needs (error -34018)."
        case .status(Self.userCanceled):
            "Access to the Keychain item was denied (error -128)."
        case .status(Self.interactionNotAllowed):
            "The Keychain is locked or couldn't ask for permission (error -25308)."
        case let .status(status):
            if let message = keychainStatusMessage(status) {
                "Keychain error \(status): \(message)"
            } else {
                "Keychain error \(status)."
            }
        case .unexpectedData:
            "The Keychain returned unexpected data."
        }
    }
}

/// Whether a token store's latest tokens are in the Keychain. When a save
/// fails the store keeps the tokens in memory, so the app works until it
/// quits, and retries the save.
public enum TokenSaveStatus: Equatable, Sendable {
    case saved
    /// The latest tokens are only in memory. `reason` says why the Keychain
    /// write failed.
    case unsaved(reason: String)

    public init(saveError error: any Error) {
        self = .unsaved(reason: (error as? LocalizedError)?.errorDescription ?? String(describing: error))
    }
}

/// One generic-password item: a `service` and `account` pair.
///
/// On macOS it lives in the login keychain, with an access list that
/// rebuilt LinUI apps can read (see `SystemKeychain`). A copy left in the
/// data protection keychain by an older build, or a login item written
/// before the current access list, is moved into the current layout on
/// first read and the old copy deleted, so the two stores can't diverge.
public struct KeychainItem: Sendable {
    public var service: String
    public var account: String
    /// Shown as the item name in Keychain Access.
    public var label: String
    public var layout: KeychainLayout
    private let backend: any KeychainBackend

    public init(
        service: String,
        account: String,
        label: String,
        backend: any KeychainBackend,
        layout: KeychainLayout = .current
    ) {
        self.service = service
        self.account = account
        self.label = label
        self.backend = backend
        self.layout = layout
    }

    /// The stored bytes, or nil when there is no item. Migrates an item from
    /// a legacy location or layout on the way.
    public func read() throws -> Data? {
        let current = try backend.read(service: service, account: account, in: layout.primary)
        var newest = current
        var legacyCopies: [KeychainLocation] = []
        for location in layout.legacy {
            let record: KeychainRecord?
            do {
                record = try backend.read(service: service, account: account, in: location)
            } catch let error as KeychainError where error.isMissingEntitlement {
                continue
            } catch {
                // A primary item still works; without one the error is the
                // reason there is no sign-in.
                if current == nil {
                    throw error
                }
                continue
            }
            guard let record else {
                continue
            }
            legacyCopies.append(location)
            if Self.isNewer(record, than: newest) {
                newest = record
            }
        }
        guard let newest else {
            return nil
        }
        if newest != current || current?.isCurrentLayout == false {
            do {
                try backend.write(
                    newest.data,
                    service: service,
                    account: account,
                    label: label,
                    in: layout.primary
                )
            } catch {
                // Keep every copy so a later launch can try again.
                return newest.data
            }
        }
        for location in legacyCopies {
            try? backend.delete(service: service, account: account, in: location)
        }
        return newest.data
    }

    /// Writes the bytes to the primary location and removes copies left in
    /// legacy locations. Throws when the primary write fails.
    public func write(_ data: Data) throws {
        try backend.write(data, service: service, account: account, label: label, in: layout.primary)
        for location in layout.legacy {
            try? backend.delete(service: service, account: account, in: location)
        }
    }

    /// Removes the item from every location. Succeeds when there is nothing
    /// to remove.
    public func delete() throws {
        try backend.delete(service: service, account: account, in: layout.primary)
        for location in layout.legacy {
            do {
                try backend.delete(service: service, account: account, in: location)
            } catch let error as KeychainError where error.isMissingEntitlement {
                continue
            }
        }
    }

    /// A legacy record replaces the primary one only when it was modified
    /// later. Without dates the primary copy wins.
    private static func isNewer(_ record: KeychainRecord, than other: KeychainRecord?) -> Bool {
        guard let other else {
            return true
        }
        guard let date = record.modified, let otherDate = other.modified else {
            return false
        }
        return date > otherDate
    }
}

/// All items under one service name, such as the Linear sign-in. Each
/// account (one per Linear workspace once there are several) is its own
/// `KeychainItem`.
public struct KeychainService: Sendable {
    public var service: String
    public var label: String
    public var layout: KeychainLayout
    private let backend: any KeychainBackend

    public init(
        service: String,
        label: String,
        backend: any KeychainBackend,
        layout: KeychainLayout = .current
    ) {
        self.service = service
        self.label = label
        self.backend = backend
        self.layout = layout
    }

    public func item(account: String) -> KeychainItem {
        KeychainItem(service: service, account: account, label: label, backend: backend, layout: layout)
    }

    /// The accounts stored under this service in any location, sorted.
    public func accounts() throws -> [String] {
        var found = try Set(backend.accounts(service: service, in: layout.primary))
        for location in layout.legacy {
            do {
                try found.formUnion(backend.accounts(service: service, in: location))
            } catch let error as KeychainError where error.isMissingEntitlement {
                continue
            }
        }
        return found.sorted()
    }

    /// Moves every account found in a legacy location into the primary one.
    /// Best effort: an item that can't be moved stays where it is and is
    /// tried again on its next read.
    public func migrateLegacyItems() {
        var legacyAccounts = Set<String>()
        for location in layout.legacy {
            if let accounts = try? backend.accounts(service: service, in: location) {
                legacyAccounts.formUnion(accounts)
            }
        }
        for account in legacyAccounts.sorted() {
            _ = try? item(account: account).read()
        }
    }
}

#if canImport(Security)
    import Security

    private func keychainStatusMessage(_ status: Int32) -> String? {
        SecCopyErrorMessageString(status, nil) as String?
    }
#else
    private func keychainStatusMessage(_: Int32) -> String? {
        nil
    }
#endif
