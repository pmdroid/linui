import Foundation

/// Everything LinUI keeps on this Mac about the signed-in account, apart from
/// the Keychain item that `TokenStore` deletes. Sign-out purges it.
///
/// Features that cache account data follow one of two conventions:
/// - files go under `accountDirectory` (Application Support) or the app's
///   Caches folder;
/// - `UserDefaults` keys start with `accountKeyPrefix`, or are added to
///   `accountKeys`.
///
/// Preferences such as the poll interval or auto-mark-read are not account
/// data and stay.
public struct LocalAccountData: Equatable, Sendable {
    /// `UserDefaults` keys under this prefix are account data.
    public static let accountKeyPrefix = "account."

    /// Account data stored under keys that predate the prefix convention.
    public static let accountKeys: [String] = [
        // Which inbox rows already raised a banner (local notifications).
        "notifications.ledger",
        // Which GitHub review requests were seen (Reviews bucket).
        "reviews.seenMarks",
    ]

    public static let fallbackBundleIdentifier = "com.pmdroid.linui"

    /// Directories that are deleted whole on sign-out.
    public var directories: [URL]
    public var keys: [String]
    public var keyPrefixes: [String]

    public init(
        directories: [URL],
        keys: [String] = LocalAccountData.accountKeys,
        keyPrefixes: [String] = [LocalAccountData.accountKeyPrefix, "review.viewed."]
    ) {
        self.directories = directories
        self.keys = keys
        self.keyPrefixes = keyPrefixes
    }

    /// The app's own Caches folder (which also holds `URLCache.shared`'s
    /// `Cache.db`) and `Application Support/<bundle id>/Account`.
    public static func standard(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        fileManager: FileManager = .default
    ) -> LocalAccountData {
        let bundleID = bundleIdentifier ?? fallbackBundleIdentifier
        var directories: [URL] = []
        if let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            directories.append(caches.appendingPathComponent(bundleID, isDirectory: true))
        }
        if let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            directories.append(accountDirectory(in: support, bundleIdentifier: bundleID))
        }
        return LocalAccountData(directories: directories)
    }

    /// Where features should write files that belong to the signed-in account.
    public static func accountDirectory(in applicationSupport: URL, bundleIdentifier: String) -> URL {
        applicationSupport
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("Account", isDirectory: true)
    }

    /// Whether `key` holds account data that sign-out removes.
    public func isAccountKey(_ key: String) -> Bool {
        keys.contains(key) || keyPrefixes.contains { key.hasPrefix($0) }
    }

    /// Deletes the directories and the account keys in `defaults`.
    ///
    /// A folder whose store is still open, that is one holding a
    /// `StoreFileLock` someone holds, is kept, so SQLite files are never
    /// deleted under a live connection. Close the store first (sign-out
    /// wipes the workspace cache before purging). A store another LinUI
    /// process has open stays until that process signs out too.
    ///
    /// Missing directories are fine. Returns the directories that still exist
    /// afterwards, so the caller can report a partial purge.
    @discardableResult
    public func purge(defaults: UserDefaults, fileManager: FileManager = .default) -> [URL] {
        for key in defaults.dictionaryRepresentation().keys where isAccountKey(key) {
            defaults.removeObject(forKey: key)
        }
        var leftovers: [URL] = []
        for directory in directories where fileManager.fileExists(atPath: directory.path) {
            let open = Self.openStoreFolders(in: directory, fileManager: fileManager)
            do {
                try Self.remove(directory, keeping: open, fileManager: fileManager)
            } catch {
                leftovers.append(directory)
                continue
            }
            if !open.isEmpty {
                leftovers.append(directory)
            }
        }
        return leftovers
    }

    /// Folders under `root` with a held store lock, as `canonicalPath`s.
    private static func openStoreFolders(in root: URL, fileManager: FileManager) -> [String] {
        guard let files = fileManager.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return []
        }
        var folders: [String] = []
        for case let file as URL in files
            where file.lastPathComponent.hasSuffix(StoreFileLock.fileSuffix) && StoreFileLock.isHeld(at: file)
        {
            folders.append(canonicalPath(file.deletingLastPathComponent()))
        }
        return folders
    }

    /// Removes `url` and everything in it, except the `kept` folders.
    private static func remove(_ url: URL, keeping kept: [String], fileManager: FileManager) throws {
        let path = canonicalPath(url)
        if kept.contains(path) {
            return
        }
        guard kept.contains(where: { $0.hasPrefix(path + "/") }) else {
            try fileManager.removeItem(at: url)
            return
        }
        for child in try fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            try remove(child, keeping: kept, fileManager: fileManager)
        }
    }

    /// One spelling per folder, so enumerated and listed URLs compare equal.
    private static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
