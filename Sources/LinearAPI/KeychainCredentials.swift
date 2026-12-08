import Foundation

/// Every LinUI sign-in on this device in one Keychain item: the Linear
/// tokens of each workspace and the GitHub credential.
///
/// The item is read on first use and cached until the other macOS app
/// changes it. Restoring any number of workspaces reads one secret.
/// Every write (sign-in, a rotated token, sign-out) rewrites the whole item.
///
/// Where the item lives comes from `KeychainItem` and its `KeychainLayout`:
/// the data protection keychain when the build has LinUI's keychain access
/// group, the login keychain otherwise.
///
/// Builds before it kept one item per sign-in (per-account items under
/// `legacyServices`). When there is no combined item yet, those are read
/// once and folded in. Their copies are deleted once the combined item is in
/// the data protection keychain; a build that can only use the login
/// keychain leaves them where they are. One that can't be read (the user
/// chose Deny) is remembered and tried again on the next launch.
public final class KeychainCredentials: @unchecked Sendable {
    public static let defaultService = "com.pmdroid.linui.sign-ins"
    public static let account = "sign-ins"
    public static let label = "LinUI sign-ins"
    /// The services older builds stored one item per account under: Linear
    /// (`KeychainTokenPersistence.defaultService`) and GitHub
    /// (`KeychainGitHubCredentialPersistence.defaultService`).
    public static let legacyServices = [
        "com.pmdroid.linui.linear-oauth",
        "com.pmdroid.linui.github-oauth",
    ]

    public let item: KeychainItem
    private let backend: any KeychainBackend
    private let legacyServices: [String]
    private let lock = NSLock()
    private let fileLock: CredentialFileLock?
    private var revision: Data?
    var isSharedAcrossProcesses: Bool {
        fileLock != nil
    }

    private var stored: StoredSignIns?
    /// The user chose Deny for the combined item. Reads don't ask again for
    /// the rest of the launch; a write (a new sign-in) does.
    private var refusal: KeychainError?

    public init(
        backend: any KeychainBackend,
        layout: KeychainLayout = .current,
        service: String = KeychainCredentials.defaultService,
        legacyServices: [String] = KeychainCredentials.legacyServices,
        coordinationURL: URL? = nil
    ) {
        self.backend = backend
        self.legacyServices = legacyServices
        fileLock = coordinationURL.map { CredentialFileLock(url: $0) }
        item = KeychainItem(
            service: service,
            account: Self.account,
            label: Self.label,
            backend: backend,
            layout: layout
        )
    }

    /// The accounts stored under `service`, sorted.
    public func accounts(service: String) throws -> [String] {
        try withSnapshot { try load().items[service]?.keys.sorted() ?? [] }
    }

    /// One sign-in's bytes, or nil when there is none.
    public func read(service: String, account: String) throws -> Data? {
        try withSnapshot { try load().items[service]?[account] }
    }

    /// Adds or replaces one sign-in and writes the item.
    public func write(_ data: Data, service: String, account: String) throws {
        try withSnapshot(writing: true) {
            var next = try load()
            next.items[service, default: [:]][account] = data
            try save(next)
        }
    }

    /// Removes one sign-in, along with any per-account copy an older build left.
    public func delete(service: String, account: String) throws {
        try withSnapshot(writing: true) {
            try delete(service: service, account: account, from: load())
        }
    }

    /// A refresh or refresh rejection applies only to the grant it acted on.
    func update(
        _ tokens: OAuthTokens?,
        replacing expected: OAuthTokens,
        service: String,
        account: String
    ) throws -> OAuthTokens? {
        try withSnapshot(writing: true) {
            var next = try load()
            let current = try next.items[service]?[account].map { try OAuthTokens(keychainData: $0) }
            guard current?.refreshToken == expected.refreshToken,
                  current?.accessToken == expected.accessToken
            else {
                return current
            }
            if let tokens {
                next.items[service, default: [:]][account] = try tokens.keychainData()
                try save(next)
            } else {
                try delete(service: service, account: account, from: next)
            }
            return tokens
        }
    }

    private func delete(service: String, account: String, from current: StoredSignIns) throws {
        var next = current
        next.unread.removeAll { $0 == LegacyKey(service: service, account: account) }
        if next.items[service]?.removeValue(forKey: account) != nil, next.items[service]?.isEmpty == true {
            next.items[service] = nil
        }
        if next != current {
            // An empty item stops older login copies from being imported again.
            try save(next)
        }
        for location in item.layout.locations {
            try? backend.delete(service: service, account: account, in: location)
        }
    }

    private func withSnapshot<T>(writing: Bool = false, _ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        if writing {
            refusal = nil
        }
        guard let fileLock else {
            return try body()
        }
        return try fileLock.withLock { file in
            let current = try file.readToEnd() ?? Data()
            if revision != current {
                stored = nil
                revision = current
            }
            if writing {
                // Invalidate other snapshots even if this process stops partway through the write.
                let next = Data(UUID().uuidString.utf8)
                try file.seek(toOffset: 0)
                try file.write(contentsOf: next)
                revision = next
            }
            return try body()
        }
    }

    // MARK: - Loading

    /// The sign-ins for the current snapshot.
    private func load() throws -> StoredSignIns {
        if let stored {
            return stored
        }
        if let refusal {
            throw refusal
        }
        var signIns = StoredSignIns()
        var location: KeychainLocation?
        var pending: [LegacyKey]
        do {
            if let found = try item.readLocated() {
                signIns = try JSONDecoder().decode(StoredSignIns.self, from: found.data)
                location = found.location
                pending = signIns.unread
            } else {
                pending = legacyKeys()
            }
        } catch let error as KeychainError where error == .status(KeychainError.userCanceled) {
            refusal = error
            throw error
        }
        let before = signIns
        if !pending.isEmpty {
            signIns.unread = migrate(pending, into: &signIns.items)
        }
        if signIns != before {
            location = try? item.write(encode(signIns))
        }
        if location == .dataProtection, !signIns.legacyItemsRemoved, signIns.unread.isEmpty {
            removeLegacyItems()
            signIns.legacyItemsRemoved = true
            _ = try? item.write(encode(signIns))
        }
        stored = signIns
        return signIns
    }

    private func save(_ next: StoredSignIns) throws {
        try item.write(encode(next))
        stored = next
    }

    private func encode(_ signIns: StoredSignIns) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(signIns)
    }

    // MARK: - Items from older builds

    /// Every per-account item older builds left, from attributes only.
    private func legacyKeys() -> [LegacyKey] {
        var keys = Set<LegacyKey>()
        for service in legacyServices {
            for location in item.layout.locations {
                let accounts = (try? backend.accounts(service: service, in: location)) ?? []
                keys.formUnion(accounts.map { LegacyKey(service: service, account: $0) })
            }
        }
        return keys.sorted { ($0.service, $0.account) < ($1.service, $1.account) }
    }

    /// Reads each legacy item into `items` and returns the ones that couldn't
    /// be read. After a Deny the rest aren't asked for this launch.
    private func migrate(_ keys: [LegacyKey], into items: inout [String: [String: Data]]) -> [LegacyKey] {
        var unread: [LegacyKey] = []
        var denied = false
        for key in keys where items[key.service]?[key.account] == nil {
            if denied {
                unread.append(key)
                continue
            }
            do {
                if let data = try newestLegacyData(for: key) {
                    items[key.service, default: [:]][key.account] = data
                }
            } catch {
                denied = (error as? KeychainError) == .status(KeychainError.userCanceled)
                unread.append(key)
            }
        }
        return unread
    }

    /// The newest copy of one legacy item across the layout's locations.
    private func newestLegacyData(for key: LegacyKey) throws -> Data? {
        var newest: KeychainRecord?
        for location in item.layout.locations {
            let record: KeychainRecord?
            do {
                record = try backend.read(service: key.service, account: key.account, in: location)
            } catch let error as KeychainError where error.isMissingEntitlement {
                continue
            }
            if let record, KeychainItem.isNewer(record, than: newest) {
                newest = record
            }
        }
        return newest?.data
    }

    /// Deletes every per-account item older builds left, once the combined
    /// item is in the data protection keychain.
    private func removeLegacyItems() {
        for key in legacyKeys() {
            for location in item.layout.locations {
                try? backend.delete(service: key.service, account: key.account, in: location)
            }
        }
    }
}

/// The combined item's contents.
struct StoredSignIns: Codable, Equatable {
    var version = 1
    /// Item bytes by service, then account: `OAuthTokens` per Linear
    /// workspace, the `GitHubCredential` under the GitHub service.
    var items: [String: [String: Data]] = [:]
    /// Per-account items of older builds that couldn't be read yet.
    var unread: [LegacyKey] = []
    /// Whether the per-account items of older builds have been deleted.
    var legacyItemsRemoved = false

    init() {}

    /// Missing fields take their defaults, so an item written by another
    /// version still reads.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        items = try container.decodeIfPresent([String: [String: Data]].self, forKey: .items) ?? [:]
        unread = try container.decodeIfPresent([LegacyKey].self, forKey: .unread) ?? []
        legacyItemsRemoved = try container.decodeIfPresent(Bool.self, forKey: .legacyItemsRemoved) ?? false
    }
}

struct LegacyKey: Codable, Hashable {
    var service: String
    var account: String
}

#if canImport(Security)
    public extension KeychainCredentials {
        /// The sign-ins in the system Keychain. Linear and GitHub share one
        /// cache per process.
        static let system = KeychainCredentials(
            backend: SystemKeychain(),
            coordinationURL: systemCoordinationURL
        )

        private static var systemCoordinationURL: URL? {
            #if os(macOS)
                URL.applicationSupportDirectory.appending(path: "com.pmdroid.linui/sign-ins.lock")
            #else
                nil
            #endif
        }
    }
#endif
