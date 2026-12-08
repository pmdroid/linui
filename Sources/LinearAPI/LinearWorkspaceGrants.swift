import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Takes the tokens from a finished sign-in. `LinearSignIn` hands them to
/// `LinearWorkspaceGrants` in the app, or straight to a `TokenStore`.
public protocol LinearGrantSaving: Sendable {
    func save(_ tokens: OAuthTokens) async throws
}

extension TokenStore: LinearGrantSaving {
    public func save(_ tokens: OAuthTokens) throws {
        try signIn(with: tokens)
    }
}

/// What happened to one workspace's grant outside a call to
/// `LinearWorkspaceGrants`.
public enum WorkspaceGrantEvent: Equatable, Sendable {
    /// Linear refused the workspace's refresh token. Its Keychain item is
    /// deleted and its store dropped; the other workspaces are untouched.
    case ended(workspaceID: String)
    /// Whether the workspace's latest tokens are in the Keychain.
    case saveStatus(workspaceID: String, TokenSaveStatus)
}

/// Every Linear workspace the user is signed in to, each with its own OAuth
/// grant, `TokenStore` and entry in the combined Keychain item
/// (`KeychainCredentials`, account = workspace id).
///
/// - `restore()` loads every stored item at launch, including the one item
///   older builds kept under `KeychainTokenPersistence.legacyAccount`. That
///   one is listed under `legacyID` until `adoptLegacy(as:)` moves it to its
///   workspace's account once the workspace is known.
/// - `add(_:)` takes a new sign-in. The workspace comes from Linear's
///   `viewer`, asked with the new access token, so a second workspace gets a
///   second item and a repeated sign-in replaces only that workspace's item.
/// - `remove(_:)` revokes one grant at Linear and deletes only its item.
/// - A store whose refresh token Linear refuses is dropped and reported on
///   `events`; the other stores keep their tokens.
public actor LinearWorkspaceGrants: LinearGrantSaving {
    /// Where a legacy single-account grant is listed until it is moved.
    public static let legacyID = KeychainTokenPersistence.legacyAccount

    public typealias MakeStore = @Sendable (any TokenPersistence) -> TokenStore
    public typealias MakeFetcher = @Sendable (any HTTPTransport) -> any AccountFetching

    /// Ended grants and Keychain save changes of every workspace, for the
    /// one observer (`LinearWorkspaces`).
    public nonisolated let events: AsyncStream<WorkspaceGrantEvent>

    private let vault: any LinearTokenVault
    private let client: OAuthTokenClient
    private let transport: any HTTPTransport
    private let makeFetcher: MakeFetcher
    private let makeStore: MakeStore
    private let eventContinuation: AsyncStream<WorkspaceGrantEvent>.Continuation

    /// Workspace ids in the order they were restored or added.
    public private(set) var ids: [String] = []
    private var stores: [String: TokenStore] = [:]
    private var forwarders: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var lastAdded: LinearAccount?

    /// - Parameters:
    ///   - client: refreshes and revokes. Every workspace uses the same
    ///     OAuth app.
    ///   - transport: sends the `viewer` requests.
    ///   - fetchAccount: the `viewer` client over a transport that adds a
    ///     token. Tests point it at a fake or at finear.
    ///   - makeStore: builds a store for one item. Defaults to a plain
    ///     `TokenStore` with `client`.
    public init(
        vault: any LinearTokenVault,
        client: OAuthTokenClient,
        transport: any HTTPTransport = URLSessionTransport(),
        fetchAccount: MakeFetcher? = nil,
        makeStore: MakeStore? = nil
    ) {
        self.vault = vault
        self.client = client
        self.transport = transport
        makeFetcher = fetchAccount ?? { LinearViewerClient(transport: $0) }
        self.makeStore = makeStore ?? { TokenStore(persistence: $0, client: client) }
        (events, eventContinuation) = AsyncStream.makeStream(of: WorkspaceGrantEvent.self)
    }

    /// The store for a workspace, or nil when it isn't signed in.
    public func store(for workspaceID: String) -> TokenStore? {
        stores[workspaceID]
    }

    public var isEmpty: Bool {
        ids.isEmpty
    }

    /// Asks Linear who `store`'s grant belongs to: the user and workspace.
    public nonisolated func accountFetcher(for store: TokenStore) -> any AccountFetching {
        makeFetcher(AuthorizedTransport(tokenStore: store, base: transport))
    }

    // MARK: - Launch

    /// Loads every stored grant and returns the workspace ids, `legacyID`
    /// included when an older build's item is still there. An item that
    /// can't be read is skipped; when none can be read, the first error is
    /// thrown.
    @discardableResult
    public func restore() async throws -> [String] {
        let accounts = try vault.storedAccounts()
        for id in ids where !accounts.contains(id) {
            unregister(id)
        }
        var firstError: (any Error)?
        for account in accounts where stores[account] == nil {
            let store = makeStore(vault.persistence(account: account))
            do {
                if try await store.restore() {
                    register(store, as: account)
                }
            } catch {
                firstError = firstError ?? error
            }
        }
        if ids.isEmpty, let firstError {
            throw firstError
        }
        return ids
    }

    /// Moves the legacy grant to `workspaceID`'s Keychain account, once its
    /// `viewer` named the workspace. When that workspace already has a
    /// grant (a move that saved the new item but couldn't delete the old
    /// one), the legacy item is deleted without a revoke, since it may be
    /// the same grant. Returns false when there was no legacy grant.
    @discardableResult
    public func adoptLegacy(as workspaceID: String) async throws -> Bool {
        guard workspaceID != Self.legacyID, let legacy = stores[Self.legacyID] else {
            return false
        }
        if stores[workspaceID] == nil {
            try await legacy.moveTokens(to: vault.persistence(account: workspaceID))
            stores[workspaceID] = legacy
            stores[Self.legacyID] = nil
            ids = ids.map { $0 == Self.legacyID ? workspaceID : $0 }
        } else {
            unregister(Self.legacyID)
            try? vault.persistence(account: Self.legacyID).delete()
        }
        return true
    }

    // MARK: - Sign-in

    /// Stores the tokens of a finished sign-in under their workspace and
    /// returns the account. Signing in to a workspace that is already
    /// signed in replaces only its tokens. Throws
    /// `LinearSignInError.accountUnavailable` when Linear can't say which
    /// workspace the grant is for; the grant is then revoked.
    @discardableResult
    public func add(_ tokens: OAuthTokens) async throws -> LinearAccount {
        let account: LinearAccount
        do {
            account = try await makeFetcher(BearerTransport(token: tokens.accessToken, base: transport))
                .fetchAccount()
        } catch {
            try? await client.revoke(refreshToken: tokens.refreshToken)
            throw LinearSignInError.accountUnavailable(LinearSignIn.describe(error))
        }
        let workspaceID = account.workspaceID
        if let existing = stores[workspaceID] {
            try await existing.signIn(with: tokens)
        } else {
            let store = makeStore(vault.persistence(account: workspaceID))
            do {
                try await store.signIn(with: tokens)
            } catch {
                try? await client.revoke(refreshToken: tokens.refreshToken)
                throw error
            }
            register(store, as: workspaceID)
        }
        lastAdded = account
        return account
    }

    public func save(_ tokens: OAuthTokens) async throws {
        try await add(tokens)
    }

    /// The account of the latest `add(_:)`, once. `LinearSignIn` saves
    /// through `save(_:)`, so the session reads the account here.
    public func takeLastAdded() -> LinearAccount? {
        defer { lastAdded = nil }
        return lastAdded
    }

    // MARK: - Sign-out

    /// Revokes one workspace's grant at Linear and deletes its Keychain
    /// item. The other workspaces stay signed in. Returns whether Linear
    /// confirmed the revoke; true when the workspace wasn't signed in.
    @discardableResult
    public func remove(_ workspaceID: String) async -> Bool {
        guard let store = stores[workspaceID] else {
            return true
        }
        unregister(workspaceID)
        return await store.signOut()
    }

    /// Signs out of every workspace. Returns whether every revoke was
    /// confirmed.
    @discardableResult
    public func removeAll() async -> Bool {
        var revoked = true
        for workspaceID in ids {
            let confirmed = await remove(workspaceID)
            revoked = revoked && confirmed
        }
        return revoked
    }

    // MARK: - Events

    private func register(_ store: TokenStore, as workspaceID: String) {
        stores[workspaceID] = store
        if !ids.contains(workspaceID) {
            ids.append(workspaceID)
        }
        let key = ObjectIdentifier(store)
        forwarders[key] = Task { [weak self] in
            await withDiscardingTaskGroup { group in
                group.addTask {
                    for await reason in store.signOuts where reason == .refreshRejected {
                        await self?.ended(store)
                    }
                }
                group.addTask {
                    for await status in store.saveStatuses {
                        await self?.forward(status, from: store)
                    }
                }
            }
        }
    }

    private func unregister(_ workspaceID: String) {
        guard let store = stores.removeValue(forKey: workspaceID) else {
            return
        }
        ids.removeAll { $0 == workspaceID }
        forwarders.removeValue(forKey: ObjectIdentifier(store))?.cancel()
    }

    private func workspaceID(of store: TokenStore) -> String? {
        stores.first { $0.value === store }?.key
    }

    private func ended(_ store: TokenStore) {
        guard let workspaceID = workspaceID(of: store) else {
            return
        }
        unregister(workspaceID)
        eventContinuation.yield(.ended(workspaceID: workspaceID))
    }

    private func forward(_ status: TokenSaveStatus, from store: TokenStore) {
        guard let workspaceID = workspaceID(of: store) else {
            return
        }
        eventContinuation.yield(.saveStatus(workspaceID: workspaceID, status))
    }
}

/// Sends a fixed access token: the `viewer` request right after a token
/// exchange, before the grant has a store.
struct BearerTransport: HTTPTransport {
    var token: String
    var base: any HTTPTransport

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await base.send(request)
    }
}
