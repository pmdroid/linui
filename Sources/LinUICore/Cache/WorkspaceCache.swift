import Foundation

/// Persistent storage for one signed-in user's workspace. The app uses the
/// SwiftData store in LinUIFeatures; tests use `InMemoryWorkspaceCache`.
public protocol WorkspaceCache: Sendable {
    /// The cached workspace, or nil when nothing is cached.
    func load() async throws -> WorkspaceSnapshot?
    /// Applies one poll's changes in a single save.
    func apply(_ changes: WorkspaceCacheChanges) async throws
    /// Stores an opened issue and its comments, replacing an older copy.
    func saveIssue(_ detail: IssueDetail) async throws
    /// Deletes every cached row, so nothing of the workspace stays on disk.
    func wipe() async throws
}

/// Keeps the snapshot in memory. For tests and previews.
public actor InMemoryWorkspaceCache: WorkspaceCache {
    public private(set) var snapshot: WorkspaceSnapshot?
    /// Set to make the next call throw, to test failure handling.
    public var failure: (any Error)?

    public init(snapshot: WorkspaceSnapshot? = nil) {
        self.snapshot = snapshot
    }

    public func setFailure(_ error: (any Error)?) {
        failure = error
    }

    public func load() throws -> WorkspaceSnapshot? {
        try throwIfFailing()
        return snapshot
    }

    public func apply(_ changes: WorkspaceCacheChanges) throws {
        try throwIfFailing()
        snapshot = changes.applied(to: snapshot)
    }

    public func saveIssue(_ detail: IssueDetail) throws {
        try throwIfFailing()
        var next = snapshot ?? WorkspaceSnapshot()
        next.issues[detail.id] = detail
        snapshot = next
    }

    public func wipe() throws {
        try throwIfFailing()
        snapshot = nil
    }

    private func throwIfFailing() throws {
        if let failure {
            throw failure
        }
    }
}

/// Connects the inbox poll and the detail pane to a `WorkspaceCache`.
///
/// - `restore()` reads the cache at launch so the window draws before the
///   first poll, and opens the session for writes.
/// - `setOwner(workspaceID:userID:)` names the workspace and Linear user
///   once the account loads. A cache written for anyone else is reset.
/// - `record(items:)` reconciles each successful poll into the cache.
/// - `recordIssue(_:)` keeps an opened issue for the next offline launch.
/// - `wipe()` deletes everything and closes the session. Writes that arrive
///   afterwards, such as a poll that was in flight during sign-out, are
///   dropped until the next `restore()`.
///
/// Cache errors never reach the UI. They are kept in `lastError`, and a
/// failed write makes the next write reload from disk first. The store
/// itself replaces a failing file with an empty one (`ManagedWorkspaceCache`),
/// so that reload starts from scratch and the next poll refills it.
public actor WorkspaceCacheSync {
    private let cache: any WorkspaceCache
    private let now: @Sendable () -> Date
    /// The cache contents as of the last load or write. Nil when unknown.
    private var mirror: WorkspaceSnapshot?
    private var isOpen = false
    /// Bumped by `wipe()`, so a write that was suspended across it is dropped.
    private var session = 0
    /// The signed-in Linear user, once known.
    private var viewerID: String?

    public private(set) var lastError: String?

    public init(cache: any WorkspaceCache, now: @escaping @Sendable () -> Date = { Date() }) {
        self.cache = cache
        self.now = now
    }

    /// Loads the cache and opens the session for writes. Returns nil when
    /// nothing is cached. An unreadable cache is wiped and treated as empty.
    public func restore() async -> WorkspaceSnapshot? {
        isOpen = true
        let started = session
        do {
            let snapshot = try await cache.load()
            guard started == session else {
                return nil
            }
            mirror = snapshot ?? WorkspaceSnapshot()
            return snapshot
        } catch {
            lastError = Self.describe(error)
            // Another process's store is left alone; it isn't ours to reset.
            if (error as? WorkspaceStoreError)?.isInUse != true {
                try? await cache.wipe()
            }
            guard started == session else {
                return nil
            }
            mirror = WorkspaceSnapshot()
            return nil
        }
    }

    /// The owner recorded in the cache: workspace and user together, since
    /// the same person has a different user in each workspace and user ids
    /// alone don't say which workspace the rows came from.
    public static func ownerKey(workspaceID: String, userID: String) -> String {
        "\(workspaceID)/\(userID)"
    }

    /// Records which workspace and user the cache is for. A cache written
    /// for another workspace or user is reset now; the next poll refills it.
    public func setOwner(workspaceID: String, userID: String) async {
        await setViewer(Self.ownerKey(workspaceID: workspaceID, userID: userID))
    }

    /// Records which Linear user is signed in. When the cache belongs to
    /// another user, its rows are deleted now; the next poll refills it.
    /// The app names the owner with `setOwner(workspaceID:userID:)`.
    public func setViewer(_ id: String) async {
        viewerID = id
        guard isOpen else {
            return
        }
        let started = session
        do {
            let cached = try await currentSnapshot()
            guard started == session, isOpen, let owner = cached?.ownerID, owner != id else {
                return
            }
            let reset = WorkspaceCacheChanges(resetsCache: true, ownerID: id, syncedAt: now())
            try await cache.apply(reset)
            guard started == session else {
                return
            }
            mirror = reset.applied(to: cached)
            lastError = nil
        } catch {
            mirror = nil
            lastError = Self.describe(error)
        }
    }

    /// Reconciles one poll into the cache. Returns the changes written, or
    /// nil when the session is closed or the write failed.
    @discardableResult
    public func record(items: [InboxItem]) async -> WorkspaceCacheChanges? {
        guard isOpen else {
            return nil
        }
        let started = session
        do {
            let cached = try await currentSnapshot()
            guard started == session, isOpen else {
                return nil
            }
            let changes = WorkspaceReconciler.reconcile(
                cached: cached,
                fetched: items,
                viewerID: viewerID,
                now: now()
            )
            try await cache.apply(changes)
            guard started == session else {
                return nil
            }
            mirror = changes.applied(to: cached)
            lastError = nil
            return changes
        } catch {
            mirror = nil
            lastError = Self.describe(error)
            return nil
        }
    }

    /// Stores an issue the user opened.
    public func recordIssue(_ detail: IssueDetail) async {
        guard isOpen else {
            return
        }
        let started = session
        do {
            if mirror?.issues[detail.id] == detail {
                return
            }
            try await cache.saveIssue(detail)
            guard started == session else {
                return
            }
            mirror?.issues[detail.id] = detail
            lastError = nil
        } catch {
            mirror = nil
            lastError = Self.describe(error)
        }
    }

    /// The inbox rows as stored on disk now, for debug exports. Nil when
    /// the session is closed (signed out) or the store can't be read.
    public func storedItems() async -> [InboxItem]? {
        guard isOpen else {
            return nil
        }
        do {
            return try await cache.load()?.items ?? []
        } catch {
            lastError = Self.describe(error)
            return nil
        }
    }

    /// Deletes the cache and closes the session. Call on every sign-out.
    public func wipe() async {
        isOpen = false
        session += 1
        mirror = nil
        viewerID = nil
        do {
            try await cache.wipe()
            lastError = nil
        } catch {
            lastError = Self.describe(error)
        }
    }

    private func currentSnapshot() async throws -> WorkspaceSnapshot? {
        if let mirror {
            return mirror
        }
        let loaded = try await cache.load()
        mirror = loaded ?? WorkspaceSnapshot()
        return loaded
    }

    private static func describe(_ error: any Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }
}

/// The offline cache of every signed-in workspace, one store each, so rows
/// of one workspace never land in another's cache. The app uses
/// `SwiftDataWorkspaceCaches` (one directory per workspace id).
public protocol WorkspaceCacheProviding: Sendable {
    /// The cache for one workspace. Each call returns a new connection to
    /// the same store, so ask once per workspace.
    func cache(for workspaceID: String) -> WorkspaceCacheSync
    /// Deletes the caches of every workspace not in `workspaceIDs`, and any
    /// cache an older build left.
    func removeCaches(keeping workspaceIDs: [String])
}
