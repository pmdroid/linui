import Foundation

/// The listener for a loopback redirect. `LoopbackRedirectServer` in the app,
/// a fake in tests.
public protocol LoopbackListening: AnyObject, Sendable {
    func start() throws
    func stop()
}

extension LoopbackRedirectServer: LoopbackListening {}

/// Runs one interactive sign-in at a time.
///
/// 1. A new `LinearAuthorization` (PKCE verifier, S256 challenge, `state`).
/// 2. For a loopback redirect, the localhost listener starts.
/// 3. `authenticate` opens the authorize URL in the platform's web
///    authentication session and returns the URL that ended it.
/// 4. The reply is checked against `state`, the code is exchanged and the
///    tokens go to the `TokenStore`.
///
/// When the session didn't capture the https redirect, the callback page
/// forwards the reply to the app scheme, and the app hands that URL to
/// `receive(_:)`. Whichever reply arrives first is used.
@MainActor
public final class LinearSignInFlow {
    /// Opens the authorize URL and returns the callback URL. Throw
    /// `LinearSignInError.cancelled` when the user closes the window.
    public typealias Authenticate = @MainActor (LinearAuthorization) async throws -> URL
    public typealias MakeLoopback = @Sendable (LoopbackEndpoint) -> any LoopbackListening

    private struct Pending {
        var attempt: Int
        var authorization: LinearAuthorization
        var continuation: CheckedContinuation<URL, any Error>
    }

    public let signIn: LinearSignIn
    private let makeLoopback: MakeLoopback
    private var pending: Pending?
    private var webTask: Task<Void, Never>?
    private var attempts = 0
    public private(set) var isSigningIn = false

    public init(
        signIn: LinearSignIn,
        makeLoopback: @escaping MakeLoopback = { LoopbackRedirectServer(endpoint: $0) }
    ) {
        self.signIn = signIn
        self.makeLoopback = makeLoopback
    }

    /// Signs in, or throws `LinearSignInError`. The tokens are in the
    /// `TokenStore` when this returns.
    public func run(authenticate: @escaping Authenticate) async throws {
        guard !isSigningIn else {
            throw LinearSignInError.alreadyInProgress
        }
        isSigningIn = true
        defer { isSigningIn = false }

        let authorization: LinearAuthorization
        do {
            authorization = try signIn.authorize()
        } catch {
            throw LinearSignInError.invalidConfiguration
        }
        var listener: (any LoopbackListening)?
        if let endpoint = authorization.loopback {
            let server = makeLoopback(endpoint)
            do {
                try server.start()
            } catch {
                throw LinearSignInError.loopbackUnavailable(port: endpoint.port)
            }
            listener = server
        }
        let callback: URL
        do {
            callback = try await waitForCallback(authorization, authenticate: authenticate)
            listener?.stop()
        } catch {
            listener?.stop()
            throw error
        }
        try await signIn.complete(authorization, callback: callback)
    }

    /// A reply forwarded to `com.pmdroid.linui://oauth/callback` from outside
    /// the web session. Returns whether a sign-in in progress took it.
    @discardableResult
    public func receive(_ url: URL) -> Bool {
        guard let pending, pending.authorization.isCallback(url) else {
            return false
        }
        webTask?.cancel()
        finish(attempt: pending.attempt, with: .success(url))
        return true
    }

    private func waitForCallback(
        _ authorization: LinearAuthorization,
        authenticate: @escaping Authenticate
    ) async throws -> URL {
        attempts += 1
        let attempt = attempts
        return try await withCheckedThrowingContinuation { continuation in
            pending = Pending(attempt: attempt, authorization: authorization, continuation: continuation)
            webTask = Task {
                let result: Result<URL, any Error>
                do {
                    result = try await .success(authenticate(authorization))
                } catch {
                    result = .failure(Self.sessionError(error))
                }
                self.finish(attempt: attempt, with: result)
            }
        }
    }

    /// Resumes the attempt once. A web session that ends after `receive(_:)`
    /// already answered, or after a newer attempt started, is ignored.
    private func finish(attempt: Int, with result: Result<URL, any Error>) {
        guard let pending, pending.attempt == attempt else {
            return
        }
        self.pending = nil
        webTask = nil
        pending.continuation.resume(with: result)
    }

    private static func sessionError(_ error: any Error) -> LinearSignInError {
        switch error {
        case let error as LinearSignInError:
            error
        case is CancellationError:
            .cancelled
        default:
            .webSessionFailed(LinearSignIn.describe(error))
        }
    }
}
