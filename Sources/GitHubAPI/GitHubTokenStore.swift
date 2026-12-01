import Foundation
import LinearAPI

public enum GitHubTokenStoreError: Error, Equatable, Sendable {
    /// GitHub isn't connected: never connected, signed out, or the session
    /// ended.
    case notConnected
}

public enum GitHubSignOutReason: Equatable, Sendable {
    /// The user chose Sign Out.
    case userRequested
    /// GitHub refused the refresh token, the refresh token expired, or a
    /// non-expiring token was revoked.
    case sessionEnded
}

/// Owns the GitHub credential for the running app.
///
/// - The credential (tokens and account) is one persisted item, rewritten
///   after every refresh.
/// - Callers ask for `accessToken()`. An expiring token is refreshed first
///   when it is within `refreshLeeway` of expiry. Concurrent callers share one
///   refresh.
/// - GitHub refresh tokens are single-use and GitHub documents no replay
///   window, so a failed refresh is not retried here. A transport error keeps
///   the credential; a refused refresh token clears it and emits
///   `.sessionEnded` on `signOuts`.
/// - A refreshed credential that can't be written to the Keychain stays in
///   memory (GitHub has already spent the old refresh token), `saveStatus`
///   turns `.unsaved` and `saveStatuses` reports it. The write is retried on
///   the next token request after `saveRetryInterval`, or by `retrySave()`.
public actor GitHubTokenStore {
    public static let defaultRefreshLeeway: TimeInterval = 5 * 60
    public static let saveRetryInterval: TimeInterval = 60

    /// Sign-out events, for the one observer that updates the UI.
    public nonisolated let signOuts: AsyncStream<GitHubSignOutReason>
    /// Changes of `saveStatus`, for the one observer that shows a warning
    /// while the latest credential is only in memory.
    public nonisolated let saveStatuses: AsyncStream<TokenSaveStatus>

    /// Whether the credential in use is also in the Keychain.
    public private(set) var saveStatus: TokenSaveStatus = .saved

    private let persistence: any GitHubCredentialPersistence
    private let client: GitHubAuthClient
    private let now: @Sendable () -> Date
    private let refreshLeeway: TimeInterval
    private let signOutContinuation: AsyncStream<GitHubSignOutReason>.Continuation
    private let saveStatusContinuation: AsyncStream<TokenSaveStatus>.Continuation
    /// When to try writing an unsaved credential again.
    private var nextSaveRetry: Date?

    private var credential: GitHubCredential?
    private var refreshTask: Task<GitHubTokens, any Error>?
    /// Bumped whenever the credential is replaced or cleared, so a refresh
    /// that finishes afterwards can't write a stale credential back.
    private var generation = 0

    public init(
        persistence: any GitHubCredentialPersistence,
        client: GitHubAuthClient,
        now: @escaping @Sendable () -> Date = { Date() },
        refreshLeeway: TimeInterval = GitHubTokenStore.defaultRefreshLeeway
    ) {
        self.persistence = persistence
        self.client = client
        self.now = now
        self.refreshLeeway = refreshLeeway
        (signOuts, signOutContinuation) = AsyncStream.makeStream(of: GitHubSignOutReason.self)
        (saveStatuses, saveStatusContinuation) = AsyncStream.makeStream(of: TokenSaveStatus.self)
    }

    /// The connected account, or nil when GitHub isn't connected.
    public var account: GitHubAccount? {
        credential?.account
    }

    /// Loads the persisted credential. Call at launch. An expired access
    /// token is refreshed on first use; a credential whose refresh token has
    /// already expired is dropped.
    @discardableResult
    public func restore() throws -> GitHubAccount? {
        guard let loaded = try persistence.load() else {
            credential = nil
            return nil
        }
        if Self.isDead(loaded.tokens, at: now()) {
            try? persistence.delete()
            credential = nil
            return nil
        }
        credential = loaded
        return loaded.account
    }

    /// Saves the credential from a completed sign-in.
    public func signIn(with newCredential: GitHubCredential) throws {
        try persistence.save(newCredential)
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        credential = newCredential
        updateSaveStatus(.saved)
    }

    /// Writes a credential that is only in memory to the Keychain again.
    /// Returns the resulting status.
    @discardableResult
    public func retrySave() -> TokenSaveStatus {
        if case .unsaved = saveStatus, let credential {
            persist(credential)
        }
        return saveStatus
    }

    /// A usable access token, refreshed first when it expires within the
    /// leeway.
    public func accessToken() async throws -> String {
        guard let tokens = credential?.tokens else {
            throw GitHubTokenStoreError.notConnected
        }
        retrySaveIfDue()
        guard let expiresAt = tokens.expiresAt,
              now() >= expiresAt.addingTimeInterval(-refreshLeeway)
        else {
            return tokens.accessToken
        }
        return try await refresh().accessToken
    }

    /// The token to retry with after the API answered 401 to `rejected`.
    /// When another request already refreshed, its token is returned without
    /// a second refresh. A non-expiring token that gets a 401 was revoked, so
    /// the credential is cleared.
    public func accessToken(replacingRejected rejected: String) async throws -> String {
        guard let tokens = credential?.tokens else {
            throw GitHubTokenStoreError.notConnected
        }
        if tokens.accessToken != rejected {
            return tokens.accessToken
        }
        if tokens.refreshToken == nil {
            clear(reason: .sessionEnded)
            throw GitHubTokenStoreError.notConnected
        }
        return try await refresh().accessToken
    }

    /// Deletes the stored credential. The grant stays listed under the
    /// user's authorized GitHub Apps until they revoke it there
    /// (`GitHubAuthEndpoint.authorizedApps`), because revoking needs the
    /// app's client secret.
    public func signOut() {
        clear(reason: .userRequested)
    }

    // MARK: - Refresh

    private func refresh() async throws -> GitHubTokens {
        if let refreshTask {
            return try await refreshTask.value
        }
        guard let current = credential else {
            throw GitHubTokenStoreError.notConnected
        }
        guard let refreshToken = current.tokens.refreshToken, !Self.isDead(current.tokens, at: now()) else {
            clear(reason: .sessionEnded)
            throw GitHubTokenStoreError.notConnected
        }
        let startedIn = generation
        let account = current.account
        let task = Task {
            try await self.performRefresh(refreshToken, account: account, startedIn: startedIn)
        }
        refreshTask = task
        defer {
            if refreshTask == task {
                refreshTask = nil
            }
        }
        return try await task.value
    }

    private func performRefresh(
        _ refreshToken: String,
        account: GitHubAccount,
        startedIn: Int
    ) async throws -> GitHubTokens {
        do {
            let fresh = try await client.refresh(using: refreshToken)
            guard startedIn == generation else {
                throw GitHubTokenStoreError.notConnected
            }
            let updated = GitHubCredential(tokens: fresh, account: account)
            // GitHub has already spent the old refresh token, so the new pair
            // is kept in memory even if the write fails. The failure is
            // reported and the write retried.
            credential = updated
            persist(updated)
            return fresh
        } catch GitHubAuthError.refreshRejected {
            if startedIn == generation {
                clear(reason: .sessionEnded)
            }
            throw GitHubTokenStoreError.notConnected
        }
    }

    // MARK: - Saving

    private func persist(_ value: GitHubCredential) {
        do {
            try persistence.save(value)
            updateSaveStatus(.saved)
        } catch {
            nextSaveRetry = now().addingTimeInterval(Self.saveRetryInterval)
            updateSaveStatus(TokenSaveStatus(saveError: error))
        }
    }

    private func retrySaveIfDue() {
        guard case .unsaved = saveStatus, let credential, let due = nextSaveRetry, now() >= due else {
            return
        }
        persist(credential)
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

    /// An expiring token whose refresh token has also expired can't be used
    /// again.
    private static func isDead(_ tokens: GitHubTokens, at date: Date) -> Bool {
        guard let expiresAt = tokens.expiresAt, expiresAt <= date else {
            return false
        }
        guard tokens.refreshToken != nil else {
            return true
        }
        if let refreshExpiry = tokens.refreshTokenExpiresAt {
            return refreshExpiry <= date
        }
        return false
    }

    private func clear(reason: GitHubSignOutReason) {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        credential = nil
        try? persistence.delete()
        updateSaveStatus(.saved)
        signOutContinuation.yield(reason)
    }
}
