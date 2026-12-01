import Foundation
import LinearAPI
import LinUICore
import os
import SwiftData

/// One SwiftData store per signed-in Linear workspace, each in its own
/// directory under `Application Support/<bundle id>/Account/WorkspaceCaches`,
/// so rows of two workspaces never share a store.
///
/// An older build's grant (`LinearWorkspaceGrants.legacyID`) keeps reading
/// the single store older builds wrote, until the grant moves to its
/// workspace and that store is wiped.
public struct SwiftDataWorkspaceCaches: WorkspaceCacheProviding {
    /// `Application Support/<bundle id>/Account`.
    public static var accountDirectory: URL {
        LocalAccountData.accountDirectory(
            in: URL.applicationSupportDirectory,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? LocalAccountData.fallbackBundleIdentifier
        )
    }

    private let root: URL
    private let legacyDirectory: URL

    /// - Parameter accountDirectory: the caches go in `WorkspaceCaches`
    ///   under it; older builds' single store is its `WorkspaceCache`.
    public init(accountDirectory: URL = SwiftDataWorkspaceCaches.accountDirectory) {
        root = accountDirectory.appending(path: "WorkspaceCaches", directoryHint: .isDirectory)
        legacyDirectory = accountDirectory.appending(path: "WorkspaceCache", directoryHint: .isDirectory)
    }

    public func cache(for workspaceID: String) -> WorkspaceCacheSync {
        WorkspaceCacheSync(cache: SwiftDataWorkspaceCache(directory: directory(for: workspaceID)))
    }

    public func removeCaches(keeping workspaceIDs: [String]) {
        let fileManager = FileManager.default
        let kept = Set(workspaceIDs
            .map { directory(for: $0).standardizedFileURL.path(percentEncoded: false) })
        if let found = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for directory in found
                where !kept.contains(directory.standardizedFileURL.path(percentEncoded: false))
            {
                try? fileManager.removeItem(at: directory)
            }
        }
        if !workspaceIDs.contains(LinearWorkspaceGrants.legacyID) {
            try? fileManager.removeItem(at: legacyDirectory)
        }
    }

    /// A directory name from the workspace id, which Linear sends as a UUID.
    private func directory(for workspaceID: String) -> URL {
        if workspaceID == LinearWorkspaceGrants.legacyID {
            return legacyDirectory
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let name = workspaceID.addingPercentEncoding(withAllowedCharacters: allowed) ?? "workspace"
        return root.appending(path: name, directoryHint: .isDirectory)
    }
}

/// The offline cache on disk, in SwiftData.
///
/// One store file holds one workspace (`SwiftDataWorkspaceCaches`).
/// `ManagedWorkspaceCache` owns its lifecycle: one container per file, closed
/// before any file is deleted, rebuilt empty when it fails, and refused while
/// another cache object or LinUI process has it open. `wipe()` deletes every
/// row, closes the store and removes its directory, so nothing of the
/// workspace stays on disk after sign-out. The next write opens a new store.
///
/// The store sits in the account directory (`LocalAccountData`), so the
/// sign-out purge of that directory removes it too, once it is closed.
///
/// Rows keep their key columns as SwiftData attributes and the rest as the
/// JSON of the LinUICore models, so the encoding is covered by the Linux tests.
public struct SwiftDataWorkspaceCache: WorkspaceCache {
    /// `Application Support/<bundle id>/Account/WorkspaceCache`.
    public static var defaultDirectory: URL {
        LocalAccountData.accountDirectory(
            in: URL.applicationSupportDirectory,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? LocalAccountData.fallbackBundleIdentifier
        )
        .appending(path: "WorkspaceCache", directoryHint: .isDirectory)
    }

    private static let logger = Logger(subsystem: "com.pmdroid.linui", category: "workspace-cache")

    private let store: ManagedWorkspaceCache

    /// - Parameter directory: where the store files live. The directory is
    ///   deleted on `wipe()`, so give each workspace's cache a directory of its own.
    public init(directory: URL = SwiftDataWorkspaceCache.defaultDirectory) {
        store = ManagedWorkspaceCache(
            directory: directory,
            opener: SwiftDataStoreOpener(),
            log: { message in Self.logger.error("\(message, privacy: .public)") }
        )
    }

    public func load() async throws -> WorkspaceSnapshot? {
        try await store.load()
    }

    public func apply(_ changes: WorkspaceCacheChanges) async throws {
        try await store.apply(changes)
    }

    public func saveIssue(_ detail: IssueDetail) async throws {
        try await store.saveIssue(detail)
    }

    public func wipe() async throws {
        try await store.wipe()
    }

    /// Closes the container and releases the store file, keeping the data.
    public func close() async {
        await store.close()
    }

    /// Whether a container is open now.
    public var isOpen: Bool {
        get async { await store.isOpen }
    }
}

/// Opens a SwiftData container on the store file.
private struct SwiftDataStoreOpener: WorkspaceStoreOpening {
    func open(at url: URL) throws -> any WorkspaceStoreConnection {
        let schema = Schema(WorkspaceModelStore.models)
        let configuration = ModelConfiguration(
            "Workspace",
            schema: schema,
            url: url,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return WorkspaceModelStore(modelContainer: container)
    }
}

// MARK: - Models

/// One inbox row (InboxItem).
@Model
final class CachedInboxItem {
    @Attribute(.unique) var itemID: String
    var createdAt: Date
    var issueID: String?
    /// JSON of the `InboxItem`.
    var payload: Data

    init(itemID: String, createdAt: Date, issueID: String?, payload: Data) {
        self.itemID = itemID
        self.createdAt = createdAt
        self.issueID = issueID
        self.payload = payload
    }
}

/// One sidebar bucket (Bucket).
@Model
final class CachedBucket {
    @Attribute(.unique) var key: String
    var position: Int
    /// JSON of `BucketRecord`.
    var payload: Data

    init(key: String, position: Int, payload: Data) {
        self.key = key
        self.position = position
        self.payload = payload
    }
}

/// One opened issue (IssueSnapshot). Its comments are deleted with it.
@Model
final class CachedIssue {
    @Attribute(.unique) var issueID: String
    var savedAt: Date
    /// JSON of the `IssueDetail`, without its comments.
    var payload: Data
    @Relationship(deleteRule: .cascade, inverse: \CachedComment.issue)
    var comments: [CachedComment] = []

    init(issueID: String, savedAt: Date, payload: Data) {
        self.issueID = issueID
        self.savedAt = savedAt
        self.payload = payload
    }
}

/// One comment of an opened issue (CommentNode).
@Model
final class CachedComment {
    @Attribute(.unique) var commentID: String
    var parentID: String?
    /// Place in the issue's comment list, so the order Linear sent survives.
    var position: Int
    /// JSON of the `IssueComment`.
    var payload: Data
    var issue: CachedIssue?

    init(commentID: String, parentID: String?, position: Int, payload: Data) {
        self.commentID = commentID
        self.parentID = parentID
        self.position = position
        self.payload = payload
    }
}

/// Who the cache belongs to and when it last synced. At most one row.
@Model
final class CachedWorkspaceInfo {
    var formatVersion: Int
    var ownerID: String?
    var syncedAt: Date?

    init(formatVersion: Int, ownerID: String?, syncedAt: Date?) {
        self.formatVersion = formatVersion
        self.ownerID = ownerID
        self.syncedAt = syncedAt
    }
}

// MARK: - Store

/// Reads and writes the models on SwiftData's serial executor.
///
/// Rows are updated in place by key. Deleting a row and inserting one with
/// the same unique key in a single save is left to SwiftData's upsert rules,
/// which is avoided here.
///
/// The container closes when the last reference to it goes, which
/// `ManagedWorkspaceCache` drops before it deletes any file.
@ModelActor
actor WorkspaceModelStore: WorkspaceStoreConnection {
    static var models: [any PersistentModel.Type] {
        [
            CachedInboxItem.self,
            CachedBucket.self,
            CachedIssue.self,
            CachedComment.self,
            CachedWorkspaceInfo.self,
        ]
    }

    func load() throws -> WorkspaceSnapshot? {
        let infos = try modelContext.fetch(FetchDescriptor<CachedWorkspaceInfo>())
        guard let info = infos.first else {
            return nil
        }
        // A cache from an older record format is dropped, not misread.
        guard info.formatVersion == WorkspaceCacheFormat.version else {
            try deleteAll()
            return nil
        }
        let items = try modelContext
            .fetch(FetchDescriptor<CachedInboxItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
            .map { try WorkspaceCacheFormat.decode(InboxItem.self, from: $0.payload) }
        let buckets = try modelContext
            .fetch(FetchDescriptor<CachedBucket>(sortBy: [SortDescriptor(\.position)]))
            .map { try WorkspaceCacheFormat.decode(BucketRecord.self, from: $0.payload) }
        var issues: [String: IssueDetail] = [:]
        for cached in try modelContext.fetch(FetchDescriptor<CachedIssue>()) {
            let snapshot = try WorkspaceCacheFormat.decode(IssueDetail.self, from: cached.payload)
            let comments = try cached.comments
                .sorted { $0.position < $1.position }
                .map { try WorkspaceCacheFormat.decode(IssueComment.self, from: $0.payload) }
            issues[cached.issueID] = snapshot.attaching(comments)
        }
        return WorkspaceSnapshot(
            ownerID: info.ownerID,
            items: items,
            buckets: buckets,
            issues: issues,
            syncedAt: info.syncedAt
        )
    }

    func apply(_ changes: WorkspaceCacheChanges) throws {
        if changes.resetsCache {
            try deleteAll()
        }
        try applyItems(upserted: changes.upsertedItems, removed: changes.removedItemIDs)
        try replaceBuckets(with: changes.buckets)
        if !changes.removedIssueIDs.isEmpty {
            let removed = Set(changes.removedIssueIDs)
            for issue in try modelContext.fetch(FetchDescriptor<CachedIssue>())
                where removed.contains(issue.issueID)
            {
                modelContext.delete(issue)
            }
        }
        let info = try workspaceInfo()
        info.ownerID = changes.ownerID ?? info.ownerID
        info.syncedAt = changes.syncedAt
        try modelContext.save()
    }

    func saveIssue(_ detail: IssueDetail) throws {
        let issueID = detail.id
        let payload = try WorkspaceCacheFormat.encode(detail.snapshotWithoutComments)
        let issue: CachedIssue
        if let existing = try modelContext.fetch(FetchDescriptor<CachedIssue>(
            predicate: #Predicate { $0.issueID == issueID }
        )).first {
            issue = existing
            issue.payload = payload
            issue.savedAt = Date()
        } else {
            issue = CachedIssue(issueID: issueID, savedAt: Date(), payload: payload)
            modelContext.insert(issue)
        }

        var oldComments = Dictionary(
            issue.comments.map { ($0.commentID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for (position, comment) in detail.comments.enumerated() {
            let commentPayload = try WorkspaceCacheFormat.encode(comment)
            if let row = oldComments.removeValue(forKey: comment.id) {
                row.parentID = comment.parentID
                row.position = position
                row.payload = commentPayload
            } else {
                let row = CachedComment(
                    commentID: comment.id,
                    parentID: comment.parentID,
                    position: position,
                    payload: commentPayload
                )
                modelContext.insert(row)
                row.issue = issue
            }
        }
        for row in oldComments.values {
            modelContext.delete(row)
        }
        _ = try workspaceInfo()
        try modelContext.save()
    }

    /// Drops unsaved changes, so nothing is written while the container goes away.
    func close() {
        modelContext.rollback()
    }

    func deleteAll() throws {
        try modelContext.delete(model: CachedComment.self)
        try modelContext.delete(model: CachedIssue.self)
        try modelContext.delete(model: CachedBucket.self)
        try modelContext.delete(model: CachedInboxItem.self)
        try modelContext.delete(model: CachedWorkspaceInfo.self)
        try modelContext.save()
    }

    private func applyItems(upserted: [InboxItem], removed: [String]) throws {
        let existing = try modelContext.fetch(FetchDescriptor<CachedInboxItem>())
        var byID = Dictionary(existing.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        for itemID in removed {
            if let row = byID.removeValue(forKey: itemID) {
                modelContext.delete(row)
            }
        }
        for item in upserted {
            let payload = try WorkspaceCacheFormat.encode(item)
            if let row = byID[item.id] {
                row.createdAt = item.createdAt
                row.issueID = item.issueID
                row.payload = payload
            } else {
                let row = CachedInboxItem(
                    itemID: item.id,
                    createdAt: item.createdAt,
                    issueID: item.issueID,
                    payload: payload
                )
                modelContext.insert(row)
                byID[item.id] = row
            }
        }
    }

    private func replaceBuckets(with buckets: [BucketRecord]) throws {
        let existing = try modelContext.fetch(FetchDescriptor<CachedBucket>())
        var byKey = Dictionary(existing.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for bucket in buckets {
            let payload = try WorkspaceCacheFormat.encode(bucket)
            if let row = byKey.removeValue(forKey: bucket.key) {
                row.position = bucket.position
                row.payload = payload
            } else {
                modelContext.insert(CachedBucket(
                    key: bucket.key,
                    position: bucket.position,
                    payload: payload
                ))
            }
        }
        for stale in byKey.values {
            modelContext.delete(stale)
        }
    }

    private func workspaceInfo() throws -> CachedWorkspaceInfo {
        if let info = try modelContext.fetch(FetchDescriptor<CachedWorkspaceInfo>()).first {
            return info
        }
        let info = CachedWorkspaceInfo(
            formatVersion: WorkspaceCacheFormat.version,
            ownerID: nil,
            syncedAt: nil
        )
        modelContext.insert(info)
        return info
    }
}
