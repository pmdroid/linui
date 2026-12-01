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

/// Owns the Linear OAuth tokens for the running app.
///
/// - The access token, refresh token and expiry live in one persisted item
///   that is rewritten after every refresh.
/// - Callers ask for `accessToken()`. Within `refreshLeeway` of expiry the
///   store refreshes first. Concurrent callers share one refresh.
/// - A lost refresh response (transport error, 429, 5xx) is retried with the
///   same refresh token, which Linear accepts for 30 minutes after rotation.
/// - A refused refresh token clears everything and emits `.refreshRejected`
///   on `signOuts`.
public actor TokenStore {
    public static let defaultRefreshLeeway: TimeInterval = 5 * 60

    /// Sign-out events, for the one observer that switches the UI back to the
    /// welcome screen.
    public nonisolated let signOuts: AsyncStream<SignOutReason>

    private let persistence: any TokenPersistence
    private let client: OAuthTokenClient
    private let now: @Sendable () -> Date
    private let refreshLeeway: TimeInterval
    private let refreshRetries: Int
    private let retryDelay: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let signOutContinuation: AsyncStream<SignOutReason>.Continuation

    private var tokens: OAuthTokens?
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
    }

    public var isSignedIn: Bool {
        tokens != nil
    }

    /// Loads the persisted tokens. Call at launch; returns whether the user is
    /// still signed in. An expired access token is refreshed on first use.
    @discardableResult
    public func restore() throws -> Bool {
        tokens = try persistence.load()
        return tokens != nil
    }

    /// Saves tokens from a completed sign-in.
    public func signIn(with newTokens: OAuthTokens) throws {
        try persistence.save(newTokens)
        replace(with: newTokens)
    }

    /// A usable access token, refreshed first when it expires within the
    /// leeway.
    public func accessToken() async throws -> String {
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
        guard let current = tokens else {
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
        clearLocalState(reason: .userRequested)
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
        let startedIn = generation
        let task = Task { try await self.performRefresh(from: current, startedIn: startedIn) }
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
                // pair is kept in memory even if the write fails; the next
                // refresh writes again.
                try? persistence.save(fresh)
                tokens = fresh
                return fresh
            } catch let error as OAuthTokenError {
                if case .rejected = error {
                    if startedIn == generation {
                        clearLocalState(reason: .refreshRejected)
                    }
                    throw TokenStoreError.signedOut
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

    // MARK: - State

    private func replace(with newTokens: OAuthTokens) {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        tokens = newTokens
    }

    private func clearLocalState(reason: SignOutReason) {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        try? persistence.delete()
        signOutContinuation.yield(reason)
    }
}
