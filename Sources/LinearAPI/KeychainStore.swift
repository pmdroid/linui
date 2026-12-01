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

    /// macOS: the data protection keychain, which has no per-app access
    /// list and so never asks for the keychain password. It needs the
    /// `keychain-access-groups` entitlement (`W363QN58YY.com.pmdroid.linui`),
    /// which only a build signed for the team with a provisioning profile
    /// has. Items that builds before it left in the login keychain move over.
    /// A build without the entitlement gets `errSecMissingEntitlement` and
    /// uses `withoutDataProtection` instead.
    public static let macOS = KeychainLayout(primary: .dataProtection, legacy: [.login])
    /// macOS builds without the keychain access group (ad hoc, or signed
    /// without a provisioning profile): the login keychain only. Nothing is
    /// moved or deleted, since the data protection keychain can't be read.
    public static let macOSLoginOnly = KeychainLayout(primary: .login, legacy: [])
    /// iOS has only the data protection keychain.
    public static let iOS = KeychainLayout(primary: .dataProtection, legacy: [])

    public static var current: KeychainLayout {
        #if os(macOS)
            .macOS
        #else
            .iOS
        #endif
    }

    /// The layout to use when the data protection keychain answers
    /// `errSecMissingEntitlement`: the login keychain alone, when this
    /// layout uses it at all. Nil otherwise (iOS).
    public var withoutDataProtection: KeychainLayout? {
        guard primary == .dataProtection, legacy.contains(.login) else {
            return nil
        }
        return .macOSLoginOnly
    }

    /// Every location this layout reads, primary first.
    public var locations: [KeychainLocation] {
        [primary] + legacy.filter { $0 != primary }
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
/// On macOS it lives in the data protection keychain when the build has
/// LinUI's keychain access group, and in the login keychain otherwise
/// (`KeychainLayout.withoutDataProtection`). A copy in a legacy location
/// (the login keychain, for an entitled build) is moved to the primary one
/// on first read and the old copy deleted, so the two can't diverge. A build
/// without the entitlement never deletes login items.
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
        try readLocated()?.data
    }

    /// The stored bytes and the location they are in now: the primary one,
    /// unless moving them there failed.
    public func readLocated() throws -> (data: Data, location: KeychainLocation)? {
        try withFallback { try read(in: $0) }
    }

    /// Writes the bytes to the primary location and removes copies left in
    /// legacy locations. Throws when the primary write fails. Returns where
    /// the bytes went.
    @discardableResult
    public func write(_ data: Data) throws -> KeychainLocation {
        try withFallback { layout in
            try backend.write(data, service: service, account: account, label: label, in: layout.primary)
            for location in layout.legacy {
                try? backend.delete(service: service, account: account, in: location)
            }
            return layout.primary
        }
    }

    /// Removes the item from every location. Succeeds when there is nothing
    /// to remove.
    public func delete() throws {
        try withFallback { layout in
            try backend.delete(service: service, account: account, in: layout.primary)
            for location in layout.legacy {
                do {
                    try backend.delete(service: service, account: account, in: location)
                } catch let error as KeychainError where error.isMissingEntitlement {
                    continue
                }
            }
        }
    }

    /// Runs `body` with `layout`, and once more with the login-only layout
    /// when this build can't use the data protection keychain.
    private func withFallback<T>(_ body: (KeychainLayout) throws -> T) throws -> T {
        do {
            return try body(layout)
        } catch let error as KeychainError where error.isMissingEntitlement {
            guard let fallback = layout.withoutDataProtection else {
                throw error
            }
            return try body(fallback)
        }
    }

    private func read(in layout: KeychainLayout) throws -> (data: Data, location: KeychainLocation)? {
        let current = try backend.read(service: service, account: account, in: layout.primary)
        var newest = current
        var newestLocation = layout.primary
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
                newestLocation = location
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
                return (newest.data, newestLocation)
            }
        }
        for location in legacyCopies {
            try? backend.delete(service: service, account: account, in: location)
        }
        return (newest.data, layout.primary)
    }

    /// A legacy record replaces the primary one only when it was modified
    /// later. Without dates the primary copy wins.
    static func isNewer(_ record: KeychainRecord, than other: KeychainRecord?) -> Bool {
        guard let other else {
            return true
        }
        guard let date = record.modified, let otherDate = other.modified else {
            return false
        }
        return date > otherDate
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
