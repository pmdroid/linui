import Foundation

/// Everything the offline cache holds for the signed-in user.
public struct WorkspaceSnapshot: Equatable, Sendable {
    /// Linear user ID the cache belongs to. Nil until a poll reported it.
    public var ownerID: String?
    /// Inbox rows from the last sync, newest first.
    public var items: [InboxItem]
    /// Sidebar buckets from the last sync, in sidebar order.
    public var buckets: [BucketRecord]
    /// Issues the user opened, keyed by issue ID, with their comments.
    public var issues: [String: IssueDetail]
    public var syncedAt: Date?

    public init(
        ownerID: String? = nil,
        items: [InboxItem] = [],
        buckets: [BucketRecord] = [],
        issues: [String: IssueDetail] = [:],
        syncedAt: Date? = nil
    ) {
        self.ownerID = ownerID
        self.items = WorkspaceReconciler.newestFirst(items)
        self.buckets = buckets
        self.issues = issues
        self.syncedAt = syncedAt
    }

    public var isEmpty: Bool {
        items.isEmpty && issues.isEmpty
    }
}

/// The writes that bring the cache in line with one poll.
public struct WorkspaceCacheChanges: Equatable, Sendable {
    /// The poll came from a different user than the cache belongs to.
    /// Delete everything before applying the rest.
    public var resetsCache: Bool
    public var ownerID: String?
    /// New rows and rows whose contents changed.
    public var upsertedItems: [InboxItem]
    /// Rows to delete: archived, snoozed, or no longer on the first page.
    public var removedItemIDs: [String]
    /// The complete bucket list; it replaces the cached one.
    public var buckets: [BucketRecord]
    /// Cached issues that no remaining row points at.
    public var removedIssueIDs: [String]
    public var syncedAt: Date

    public init(
        resetsCache: Bool = false,
        ownerID: String? = nil,
        upsertedItems: [InboxItem] = [],
        removedItemIDs: [String] = [],
        buckets: [BucketRecord] = [],
        removedIssueIDs: [String] = [],
        syncedAt: Date
    ) {
        self.resetsCache = resetsCache
        self.ownerID = ownerID
        self.upsertedItems = upsertedItems
        self.removedItemIDs = removedItemIDs
        self.buckets = buckets
        self.removedIssueIDs = removedIssueIDs
        self.syncedAt = syncedAt
    }

    /// `snapshot` after these writes. Stores that keep the whole snapshot in
    /// memory use this; the SwiftData store applies the same rules row by row.
    public func applied(to snapshot: WorkspaceSnapshot?) -> WorkspaceSnapshot {
        var base = resetsCache ? WorkspaceSnapshot() : (snapshot ?? WorkspaceSnapshot())
        let removed = Set(removedItemIDs)
        var byID = Dictionary(
            base.items.filter { !removed.contains($0.id) }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for item in upsertedItems {
            byID[item.id] = item
        }
        for issueID in removedIssueIDs {
            base.issues[issueID] = nil
        }
        return WorkspaceSnapshot(
            ownerID: ownerID ?? base.ownerID,
            items: Array(byID.values),
            buckets: buckets,
            issues: base.issues,
            syncedAt: syncedAt
        )
    }
}

/// Decides how a poll changes the cache. Pure, so it is tested without a store.
///
/// - Rows in the poll are upserted. Rows that are cached but missing from the
///   poll were archived (or fell off the first page) and are removed.
/// - Snoozed rows (`snoozedUntilAt` in the future) are removed too, so a cold
///   launch does not bring them back before they wake.
/// - Opened issues stay while some remaining row points at them.
/// - A poll from another Linear user than the cache's owner resets the cache.
public enum WorkspaceReconciler {
    public static func reconcile(
        cached: WorkspaceSnapshot?,
        fetched: [InboxItem],
        viewerID: String?,
        now: Date
    ) -> WorkspaceCacheChanges {
        let ownerChanged = cached?.ownerID != nil && viewerID != nil && cached?.ownerID != viewerID
        let base = ownerChanged ? nil : cached
        let kept = cacheable(fetched, now: now)
        let diff = InboxDiff.between(previous: base?.items ?? [], current: kept)
        let referenced = Set(kept.compactMap(\.issueID))
        let orphanedIssues = (base?.issues.keys).map { keys in
            keys.filter { !referenced.contains($0) }.sorted()
        } ?? []
        return WorkspaceCacheChanges(
            resetsCache: ownerChanged,
            ownerID: viewerID ?? base?.ownerID,
            upsertedItems: diff.inserted + diff.updated,
            removedItemIDs: diff.removedIDs,
            buckets: BucketRecord.buckets(for: kept),
            removedIssueIDs: orphanedIssues,
            syncedAt: now
        )
    }

    /// The rows worth keeping: snoozed ones dropped, duplicate IDs collapsed
    /// to the first occurrence, newest first.
    public static func cacheable(_ items: [InboxItem], now: Date) -> [InboxItem] {
        var seen = Set<String>()
        let unique = items.filter { item in
            guard !isSnoozed(item, now: now) else {
                return false
            }
            return seen.insert(item.id).inserted
        }
        return newestFirst(unique)
    }

    public static func isSnoozed(_ item: InboxItem, now: Date) -> Bool {
        guard let until = item.snoozedUntilAt else {
            return false
        }
        return until > now
    }

    static func newestFirst(_ items: [InboxItem]) -> [InboxItem] {
        items.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id < rhs.id
        }
    }
}
