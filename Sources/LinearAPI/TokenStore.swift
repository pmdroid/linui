import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum TokenStoreError: Error, Equatable, Sendable {
    /// No tokens: never signed in, signed out, or the refresh token was refused.
    case signedOut
}

public enum SignOutReason: Equatable, Sendable {
    /// The user chose Sign Out.
    case userRequested
    /// Linear refused the refresh token (expired after 30 days, or revoked).
    case refreshRejected
}

/// Owns one Linear workspace's OAuth tokens. `LinearWorkspaceGrants` keeps
/// one store per signed-in workspace, so refreshing, revoking or losing one
/// grant never touches another.
///
/// - The access token, refresh token and expiry live in one persisted item
///   that is rewritten after every refresh.
/// - Callers ask for `accessToken()`. Within `refreshLeeway` of expiry the
///   store refreshes first. Concurrent callers share one refresh.
/// - A lost refresh response (transport error, 429, 5xx) is retried with the
///   same refresh token, which Linear accepts for 30 minutes after rotation.
/// - A refused refresh token clears everything and emits `.refreshRejected`
///   on `signOuts`.
/// - A refreshed pair that can't be written to the Keychain stays in memory
///   (Linear has already rotated the refresh token), `saveStatus` turns
///   `.unsaved` and `saveStatuses` reports it. The write is retried on the
///   next token request after `saveRetryInterval`, or by `retrySave()`.
public actor TokenStore {
    public static let defaultRefreshLeeway: TimeInterval = 5 * 60
    public static let saveRetryInterval: TimeInterval = 60

    /// Sign-out events, for the one observer (`LinearWorkspaceGrants`) that
    /// drops the workspace.
    public nonisolated let signOuts: AsyncStream<SignOutReason>
    /// Changes of `saveStatus`, for the one observer that shows a warning
    /// while the latest tokens are only in memory.
    public nonisolated let saveStatuses: AsyncStream<TokenSaveStatus>

    /// Whether the tokens in use are also in the Keychain.
    public private(set) var saveStatus: TokenSaveStatus = .saved

    private var persistence: any TokenPersistence
    private let client: OAuthTokenClient
    private let now: @Sendable () -> Date
    private let refreshLeeway: TimeInterval
    private let refreshRetries: Int
    private let retryDelay: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let signOutContinuation: AsyncStream<SignOutReason>.Continuation
    private let saveStatusContinuation: AsyncStream<TokenSaveStatus>.Continuation
    /// When to try writing unsaved tokens again.
    private var nextSaveRetry: Date?

    private var tokens: OAuthTokens?
    /// Kept during failed refresh saves so a retry still checks the original grant.
    private var savedTokens: OAuthTokens?

    private var sharedPersistence: KeychainTokenPersistence? {
        guard let keychain = persistence as? KeychainTokenPersistence, keychain.isSharedAcrossProcesses else {
            return nil
        }
        return keychain
    }

    private var refreshTask: Task<OAuthTokens, any Error>?
    /// Bumped whenever the tokens are replaced or cleared, so a refresh that
    /// finishes afterwards can't write stale tokens back.
    private var generation = 0

    public init(
        persistence: any TokenPersistence,
        client: OAuthTokenClient,
        now: @escaping @Sendable () -> Date = { Date() },
        refreshLeeway: TimeInterval = TokenStore.defaultRefreshLeeway,
        refreshRetries: Int = 2,
        retryDelay: Duration = .seconds(2),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.persistence = persistence
        self.client = client
        self.now = now
        self.refreshLeeway = refreshLeeway
        self.refreshRetries = refreshRetries
        self.retryDelay = retryDelay
        self.sleep = sleep
        (signOuts, signOutContinuation) = AsyncStream.makeStream(of: SignOutReason.self)
        (saveStatuses, saveStatusContinuation) = AsyncStream.makeStream(of: TokenSaveStatus.self)
    }

    public var isSignedIn: Bool {
        tokens != nil
    }

    /// Loads the persisted tokens. Call at launch; returns whether the user is
    /// still signed in. An expired access token is refreshed on first use.
    @discardableResult
    public func restore() throws -> Bool {
        tokens = try persistence.load()
        savedTokens = tokens
        return tokens != nil
    }

    /// Saves tokens from a completed sign-in.
    public func signIn(with newTokens: OAuthTokens) throws {
        try persistence.save(newTokens)
        replace(with: newTokens)
        savedTokens = newTokens
        updateSaveStatus(.saved)
    }

    /// Saves the tokens to `destination`, then deletes the item they were in,
    /// and keeps using `destination`. `LinearWorkspaceGrants` uses it to move
    /// a grant from the legacy Keychain account to its workspace's account.
    /// Throws `TokenStoreError.signedOut` without tokens, or the save error,
    /// in which case nothing changes.
    public func moveTokens(to destination: any TokenPersistence) throws {
        guard let tokens else {
            throw TokenStoreError.signedOut
        }
        try destination.save(tokens)
        // A copy left behind is dropped as a duplicate on a later launch.
        try? persistence.delete()
        persistence = destination
        savedTokens = tokens
        updateSaveStatus(.saved)
    }

    /// Writes tokens that are only in memory to the Keychain again. Returns
    /// the resulting status.
    @discardableResult
    public func retrySave() -> TokenSaveStatus {
        if case .unsaved = saveStatus, let tokens {
            persist(tokens)
        }
        return saveStatus
    }

    /// A usable access token, refreshed first when it expires within the
    /// leeway.
    public func accessToken() async throws -> String {
        retrySaveIfDue()
        guard let tokens else {
            throw TokenStoreError.signedOut
        }
        if now() < tokens.expiresAt.addingTimeInterval(-refreshLeeway) {
            return tokens.accessToken
        }
        return try await refresh().accessToken
    }

    /// The token to retry with after the API answered 401 to `rejected`.
    /// When another request already refreshed, its token is returned without
    /// a second refresh.
    public func accessToken(replacingRejected rejected: String) async throws -> String {
        guard let tokens else {
            throw TokenStoreError.signedOut
        }
        if tokens.accessToken != rejected {
            return tokens.accessToken
        }
        return try await refresh().accessToken
    }

    /// Revokes the grant at Linear, then deletes the stored item.
    ///
    /// Local state is cleared even when Linear can't be reached. Returns
    /// whether the server confirmed the revoke.
    @discardableResult
    public func signOut() async -> Bool {
        let latest = try? sharedPersistence?.loadLatest()
        guard let current = latest ?? tokens else {
            clearLocalState(reason: .userRequested)
            return true
        }
        // Stop handing out the token and drop any refresh in flight before
        // the network call, so nothing re-saves tokens behind the revoke.
        tokens = nil
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil

        var revoked = true
        do {
            try await client.revoke(refreshToken: current.refreshToken)
        } catch {
            revoked = false
        }
        if let sharedPersistence, let savedTokens = latest ?? savedTokens {
            _ = try? sharedPersistence.update(nil, replacing: savedTokens)
            clearLocalState(reason: .userRequested, deletePersisted: false)
        } else {
            clearLocalState(reason: .userRequested)
        }
        return revoked
    }

    // MARK: - Refresh

    private func refresh() async throws -> OAuthTokens {
        if let refreshTask {
            return try await refreshTask.value
        }
        guard let current = tokens else {
            throw TokenStoreError.signedOut
        }
        if let sharedPersistence, saveStatus == .saved {
            guard let latest = try sharedPersistence.loadLatest() else {
                clearLocalState(reason: .refreshRejected, deletePersisted: false)
                throw TokenStoreError.signedOut
            }
            if latest.refreshToken != current.refreshToken {
                tokens = latest
                savedTokens = latest
                if now() < latest.expiresAt.addingTimeInterval(-refreshLeeway) {
                    return latest
                }
            }
        }
        let startedIn = generation
        let refreshTokens = tokens ?? current
        let task = Task { try await self.performRefresh(from: refreshTokens, startedIn: startedIn) }
        refreshTask = task
        defer {
            if refreshTask == task {
                refreshTask = nil
            }
        }
        return try await task.value
    }

    private func performRefresh(from current: OAuthTokens, startedIn: Int) async throws -> OAuthTokens {
        var attempt = 0
        while true {
            guard startedIn == generation else {
                throw TokenStoreError.signedOut
            }
            do {
                let fresh = try await client.refresh(using: current.refreshToken)
                guard startedIn == generation else {
                    throw TokenStoreError.signedOut
                }
                // Linear has already rotated the refresh token, so the new
                // pair is kept in memory even if the write fails. The
                // failure is reported and the write retried.
                tokens = fresh
                persist(fresh)
                guard let tokens else {
                    throw TokenStoreError.signedOut
                }
                return tokens
            } catch let error as OAuthTokenError {
                if case .rejected = error {
                    guard startedIn == generation else {
                        throw TokenStoreError.signedOut
                    }
                    return try recoverRejectedRefresh()
                }
                guard attempt < refreshRetries else {
                    throw error
                }
            } catch let error as TokenStoreError {
                throw error
            } catch {
                // The request may have reached Linear and rotated the token
                // before the response was lost. Replaying the same refresh
                // token within 30 minutes returns the new pair.
                guard attempt < refreshRetries, !(error is CancellationError) else {
                    throw error
                }
            }
            attempt += 1
            try await sleep(retryDelay * attempt)
        }
    }

    private func recoverRejectedRefresh() throws -> OAuthTokens {
        if let sharedPersistence, let savedTokens {
            if let replacement = try sharedPersistence.update(nil, replacing: savedTokens) {
                tokens = replacement
                self.savedTokens = replacement
                updateSaveStatus(.saved)
                return replacement
            }
            clearLocalState(reason: .refreshRejected, deletePersisted: false)
        } else {
            clearLocalState(reason: .refreshRejected)
        }
        throw TokenStoreError.signedOut
    }

    // MARK: - Saving

    private func persist(_ value: OAuthTokens) {
        do {
            if let sharedPersistence, let savedTokens {
                guard let winner = try sharedPersistence.update(value, replacing: savedTokens) else {
                    clearLocalState(reason: .refreshRejected, deletePersisted: false)
                    return
                }
                tokens = winner
                self.savedTokens = winner
            } else {
                try persistence.save(value)
                savedTokens = value
            }
            updateSaveStatus(.saved)
        } catch {
            nextSaveRetry = now().addingTimeInterval(Self.saveRetryInterval)
            updateSaveStatus(TokenSaveStatus(saveError: error))
        }
    }

    private func retrySaveIfDue() {
        guard case .unsaved = saveStatus, let tokens, let due = nextSaveRetry, now() >= due else {
            return
        }
        persist(tokens)
    }

    private func updateSaveStatus(_ status: TokenSaveStatus) {
        if status == .saved {
            nextSaveRetry = nil
        }
        guard status != saveStatus else {
            return
        }
        saveStatus = status
        saveStatusContinuation.yield(status)
    }

    // MARK: - State

    private func replace(with newTokens: OAuthTokens) {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        tokens = newTokens
    }

    private func clearLocalState(reason: SignOutReason, deletePersisted: Bool = true) {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        savedTokens = nil
        if deletePersisted {
            try? persistence.delete()
        }
        updateSaveStatus(.saved)
        signOutContinuation.yield(reason)
    }
}
