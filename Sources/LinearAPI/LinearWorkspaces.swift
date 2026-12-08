import Foundation
import LinUICore
import Observation

/// The Linear workspaces the user is signed in to, and which one the window
/// shows.
///
/// Each workspace has its own `TokenStore` (from `grants`) and offline
/// cache (from `caches`). The inbox, issue detail and poller use only the
/// selected workspace's, so switching never mixes rows of two workspaces.
///
/// - `restore()` at launch; a grant left by an older build is moved to its
///   workspace's Keychain account once its `viewer` loads.
/// - `didSignIn()` after `LinearSignIn` saved a grant through `grants`.
/// - `select(_:)` switches; `remove(_:)` signs out of one workspace and
///   `removeAll()` out of every one.
/// - `follow(onEnded:)` drops a workspace whose refresh token Linear refused.
@MainActor
@Observable
public final class LinearWorkspaces {
    public struct Workspace: Identifiable, Sendable {
        /// The workspace id, or `LinearWorkspaceGrants.legacyID` for an older
        /// build's grant until its workspace is known.
        public let id: String
        public let tokenStore: TokenStore
        public let cache: WorkspaceCacheSync?
        /// The user and workspace from `viewer`. Nil until loaded; kept from
        /// the last launch so the switcher can name the workspace offline.
        public internal(set) var account: LinearAccount?
        /// Why the account couldn't be loaded, for Settings.
        public internal(set) var accountError: String?
        /// Set while this workspace's refreshed tokens are only in memory.
        public internal(set) var saveWarning: String?
        public internal(set) var isLoadingAccount = false

        public init(
            id: String,
            tokenStore: TokenStore,
            cache: WorkspaceCacheSync?,
            account: LinearAccount? = nil
        ) {
            self.id = id
            self.tokenStore = tokenStore
            self.cache = cache
            self.account = account
        }

        /// An older build's grant whose workspace isn't known yet.
        public var isAwaitingMigration: Bool {
            id == LinearWorkspaceGrants.legacyID
        }
    }

    public private(set) var workspaces: [Workspace] = []
    public private(set) var selectedID: String?

    public let grants: LinearWorkspaceGrants
    @ObservationIgnored private let caches: (any WorkspaceCacheProviding)?
    @ObservationIgnored private let defaults: UserDefaults

    /// - Parameters:
    ///   - caches: each workspace's offline cache. Nil keeps nothing on disk.
    ///   - defaults: where the workspace list and selection are kept.
    public init(
        grants: LinearWorkspaceGrants,
        caches: (any WorkspaceCacheProviding)? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.grants = grants
        self.caches = caches
        self.defaults = defaults
    }

    public var selected: Workspace? {
        workspaces.first { $0.id == selectedID }
    }

    public var isEmpty: Bool {
        workspaces.isEmpty
    }

    public func workspace(_ id: String) -> Workspace? {
        workspaces.first { $0.id == id }
    }

    // MARK: - Launch

    /// Loads every stored grant, in the order the switcher last listed them,
    /// and selects the workspace selected last time. A grant left by an
    /// older build is moved to its workspace before this returns when
    /// Linear can be reached. Returns whether any workspace is signed in.
    /// A Keychain error is thrown when no grant could be read.
    @discardableResult
    public func restore() async throws -> Bool {
        let ids: [String]
        do {
            ids = try await grants.restore()
        } catch {
            if workspaces.isEmpty {
                caches?.removeCaches(keeping: [])
            }
            throw error
        }
        let saved = LinearWorkspaceDirectory.load(from: defaults)
        var ordered = saved.entries.map(\.id).filter { ids.contains($0) }
        ordered += ids.filter { !ordered.contains($0) }
        var restored: [Workspace] = []
        for id in ordered {
            guard let store = await grants.store(for: id) else {
                continue
            }
            if let existing = workspace(id), existing.tokenStore === store {
                restored.append(existing)
                continue
            }
            let account = saved.entries.first { $0.id == id }?.account
            restored.append(Workspace(
                id: id,
                tokenStore: store,
                cache: caches?.cache(for: id),
                account: account
            ))
        }
        let removed = workspaces.filter { old in !restored.contains { $0.id == old.id } }
        workspaces = restored
        let kept = restored.map(\.id)
        selectedID = saved.selectedID.flatMap { kept.contains($0) ? $0 : nil } ?? kept.first
        caches?.removeCaches(keeping: kept)
        save()
        for workspace in removed {
            await workspace.cache?.wipe()
        }
        if workspace(LinearWorkspaceGrants.legacyID) != nil {
            await loadAccount(LinearWorkspaceGrants.legacyID)
        }
        return !workspaces.isEmpty
    }

    /// Loads the account of every workspace, one after another.
    public func loadAccounts(onlyMissing: Bool = false) async {
        for id in workspaces.filter({ !onlyMissing || $0.account == nil }).map(\.id) {
            await loadAccount(id)
        }
    }

    /// Asks Linear for one workspace's user and workspace, and ties its
    /// cache to them. For an older build's grant this is when it moves to
    /// its workspace's Keychain account.
    public func loadAccount(_ id: String) async {
        guard let index = index(of: id), !workspaces[index].isLoadingAccount else {
            return
        }
        let store = workspaces[index].tokenStore
        workspaces[index].isLoadingAccount = true
        workspaces[index].accountError = nil
        let result: Result<LinearAccount, any Error>
        do {
            result = try await .success(grants.accountFetcher(for: store).fetchAccount())
        } catch {
            result = .failure(error)
        }
        // Removed or moved while loading.
        guard let index = self.index(of: id), workspaces[index].tokenStore === store else {
            return
        }
        workspaces[index].isLoadingAccount = false
        switch result {
        case let .failure(error):
            workspaces[index].accountError = "Couldn't load your Linear account. \(Self.describe(error))"
        case let .success(account):
            if id == LinearWorkspaceGrants.legacyID {
                await adoptLegacy(account, store: store)
            } else {
                await apply(account, to: id)
            }
        }
    }

    /// After `LinearSignIn` saved a grant through `grants`: lists the
    /// workspace (or updates it, for a repeated sign-in) and selects it.
    /// Returns the account, or nil when no sign-in was saved.
    @discardableResult
    public func didSignIn() async -> LinearAccount? {
        guard let account = await grants.takeLastAdded(),
              let store = await grants.store(for: account.workspaceID)
        else {
            return nil
        }
        let id = account.workspaceID
        if index(of: id) == nil {
            workspaces.append(Workspace(id: id, tokenStore: store, cache: caches?.cache(for: id)))
        }
        selectedID = id
        await apply(account, to: id)
        return account
    }

    // MARK: - Switching and signing out

    /// Shows another signed-in workspace. Unknown ids are ignored.
    public func select(_ id: String) {
        guard index(of: id) != nil, selectedID != id else {
            return
        }
        selectedID = id
        save()
    }

    /// Signs out of one workspace: its cached inbox is deleted, its grant is
    /// revoked at Linear and only its Keychain item is deleted. Another
    /// workspace is selected when it was the selected one. Returns whether
    /// Linear confirmed the revoke.
    @discardableResult
    public func remove(_ id: String) async -> Bool {
        guard let index = index(of: id) else {
            return true
        }
        let removed = drop(at: index)
        // Before the revoke, so a poll that lands meanwhile writes nothing.
        await removed.cache?.wipe()
        return await grants.remove(id)
    }

    /// Signs out of every workspace. Returns whether every revoke was
    /// confirmed.
    @discardableResult
    public func removeAll() async -> Bool {
        let removed = workspaces
        workspaces = []
        selectedID = nil
        save()
        for workspace in removed {
            await workspace.cache?.wipe()
        }
        caches?.removeCaches(keeping: [])
        return await grants.removeAll()
    }

    /// Writes in-memory tokens to the Keychain again, for every workspace
    /// whose save failed.
    public func retrySave() async {
        for workspace in workspaces where workspace.saveWarning != nil {
            let status = await workspace.tokenStore.retrySave()
            if let index = index(of: workspace.id) {
                workspaces[index].saveWarning = Self.warning(for: status)
            }
        }
    }

    /// Follows `grants.events` until cancelled. A workspace whose grant
    /// ended is removed with its cache, then handed to `onEnded`; the other
    /// workspaces stay signed in.
    public func follow(onEnded: @MainActor (Workspace) async -> Void) async {
        for await event in grants.events {
            switch event {
            case let .ended(id):
                guard let index = index(of: id) else {
                    continue
                }
                let removed = drop(at: index)
                await removed.cache?.wipe()
                await onEnded(removed)
            case let .saveStatus(id, status):
                if let index = index(of: id) {
                    workspaces[index].saveWarning = Self.warning(for: status)
                }
            }
        }
    }

    // MARK: - Private

    private func index(of id: String) -> Int? {
        workspaces.firstIndex { $0.id == id }
    }

    private func drop(at index: Int) -> Workspace {
        let removed = workspaces.remove(at: index)
        if selectedID == removed.id {
            selectedID = workspaces.first?.id
        }
        save()
        return removed
    }

    private func apply(_ account: LinearAccount, to id: String) async {
        guard let index = index(of: id) else {
            return
        }
        workspaces[index].account = account
        workspaces[index].accountError = nil
        save()
        let cache = workspaces[index].cache
        await cache?.setOwner(workspaceID: account.workspaceID, userID: account.userID)
    }

    /// Moves the older build's grant to its workspace's Keychain account and
    /// lists it under the workspace id. Its old cache, written before caches
    /// were per workspace, is deleted; the next poll fills the new one.
    private func adoptLegacy(_ account: LinearAccount, store: TokenStore) async {
        let legacyID = LinearWorkspaceGrants.legacyID
        let workspaceID = account.workspaceID
        do {
            try await grants.adoptLegacy(as: workspaceID)
        } catch {
            // The Keychain write failed. The grant keeps working from the old
            // item and the move is tried again at the next launch.
            await apply(account, to: legacyID)
            return
        }
        guard let index = index(of: legacyID) else {
            return
        }
        let legacy = workspaces.remove(at: index)
        if self.index(of: workspaceID) == nil {
            let moved = Workspace(
                id: workspaceID,
                tokenStore: store,
                cache: caches?.cache(for: workspaceID),
                account: account
            )
            workspaces.insert(moved, at: index)
        }
        if selectedID == legacyID {
            selectedID = workspaceID
        }
        save()
        await legacy.cache?.wipe()
        await apply(account, to: workspaceID)
    }

    private func save() {
        LinearWorkspaceDirectory(
            entries: workspaces.map { LinearWorkspaceDirectory.Entry(id: $0.id, account: $0.account) },
            selectedID: selectedID
        )
        .save(to: defaults)
    }

    private static func warning(for status: TokenSaveStatus) -> String? {
        switch status {
        case .saved:
            nil
        case let .unsaved(reason):
            "LinUI couldn't save the refreshed Linear sign-in to the Keychain, so you'd have to "
                + "sign in again after quitting. LinUI keeps trying. \(reason)"
        }
    }

    private static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
