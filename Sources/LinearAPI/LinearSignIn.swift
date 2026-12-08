import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// How the web authentication session recognizes the end of sign-in.
public enum OAuthCallbackRoute: Equatable, Sendable {
    /// The session captures the redirect to this https URL before the page
    /// loads. Needs macOS 14.4 or iOS 17.4 and the associated domain.
    case https(host: String, path: String)
    /// The session waits for a URL with this scheme. A page in between
    /// forwards there: the loopback listener in development, and
    /// `Site/linear/callback.js` when the https redirect wasn't captured.
    case customScheme(String)
}

/// One sign-in attempt: the authorize URL plus the PKCE verifier and `state`
/// that check and finish it. Every attempt gets a new one.
public struct LinearAuthorization: Sendable {
    public let config: OAuthClientConfig
    public let pkce: PKCE
    public let state: String
    public let url: URL
    public let appCallback: URL

    public init(
        config: OAuthClientConfig,
        pkce: PKCE = .generate(),
        state: String = OAuthState.generate(),
        authorizeEndpoint: URL = LinearEndpoint.authorize,
        appCallback: URL = LinearRedirect.appFallback
    ) throws {
        let request = OAuthAuthorizeRequest(config: config, state: state, codeChallenge: pkce.challenge)
        guard let url = request.url(base: authorizeEndpoint) else {
            throw LinearSignInError.invalidConfiguration
        }
        self.config = config
        self.pkce = pkce
        self.state = state
        self.url = url
        self.appCallback = appCallback
    }

    public var redirectURI: String {
        config.linearRedirectURI
    }

    /// An https redirect is captured by the session itself. Any other
    /// redirect comes back through the app scheme.
    public var route: OAuthCallbackRoute {
        if let components = URLComponents(string: redirectURI),
           components.scheme?.lowercased() == "https",
           let host = components.host
        {
            return .https(host: host, path: components.path.isEmpty ? "/" : components.path)
        }
        return .customScheme(appCallback.scheme ?? LinearRedirect.appScheme)
    }

    /// The local listener to run during sign-in, for a loopback redirect URI.
    public var loopback: LoopbackEndpoint? {
        LoopbackRedirect.endpoint(for: redirectURI)
    }

    /// Whether `url` is a reply to a sign-in: the redirect URI itself or the
    /// app-scheme URL the callback page and the loopback listener forward to.
    public func isCallback(_ url: URL) -> Bool {
        Self.sameEndpoint(url, appCallback.absoluteString) || Self.sameEndpoint(url, redirectURI)
    }

    /// The authorization code from Linear's reply, once the reply is shown
    /// to answer this request.
    ///
    /// The `state` is checked before anything else in the reply is used. A
    /// reply with the wrong `state` may come from another sign-in or from a
    /// page that wants the app to use its code, so it is dropped whole.
    public func code(from callback: URL) throws -> String {
        guard isCallback(callback),
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems
        else {
            throw LinearSignInError.unexpectedCallback
        }
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        let returnedState = value("state")
        if let error = value("error") {
            // Linear sends `state` back with errors too. One that doesn't
            // match is not a reply to this request.
            if let returnedState, returnedState != state {
                throw LinearSignInError.stateMismatch
            }
            if error == "access_denied" {
                throw LinearSignInError.denied
            }
            throw LinearSignInError
                .authorizationFailed(String((value("error_description") ?? error).prefix(200)))
        }
        guard returnedState == state else {
            throw LinearSignInError.stateMismatch
        }
        guard let code = value("code") else {
            throw LinearSignInError.missingCode
        }
        return code
    }

    private static func sameEndpoint(_ url: URL, _ redirectURI: String) -> Bool {
        guard let expected = URLComponents(string: redirectURI),
              let actual = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return false
        }
        return actual.scheme?.lowercased() == expected.scheme?.lowercased()
            && actual.host?.lowercased() == expected.host?.lowercased()
            && actual.port == expected.port
            && actual.path == expected.path
    }
}

public extension LinearRedirect {
    /// `com.pmdroid.linui://oauth/callback`, with any query.
    static func isAppCallback(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        return components.scheme?.lowercased() == appScheme.lowercased()
            && components.host?.lowercased() == appFallback.host?.lowercased()
            && components.path == appFallback.path
    }
}

/// Linear sign-in for a public client: build the authorize URL, check the
/// reply, exchange the code with the PKCE verifier, and hand the tokens to
/// `grants`. The client secret is never used.
///
/// Linear's authorize page chooses the workspace, so every sign-in may be
/// for another one. In the app `grants` is `LinearWorkspaceGrants`, which
/// keeps each workspace's tokens apart.
public struct LinearSignIn: Sendable {
    public var config: OAuthClientConfig
    /// Must use `config.linearClientID`.
    public var tokenClient: OAuthTokenClient
    /// Where the tokens go once the code is exchanged.
    public var grants: any LinearGrantSaving
    public var appCallback: URL

    public init(
        config: OAuthClientConfig,
        tokenClient: OAuthTokenClient,
        grants: any LinearGrantSaving,
        appCallback: URL = LinearRedirect.appFallback
    ) {
        self.config = config
        self.tokenClient = tokenClient
        self.grants = grants
        self.appCallback = appCallback
    }

    /// Saves straight into one store, for a single account.
    public init(config: OAuthClientConfig, tokenClient: OAuthTokenClient, tokenStore: TokenStore) {
        self.init(config: config, tokenClient: tokenClient, grants: tokenStore)
    }

    /// A new attempt with a fresh verifier and `state`.
    public func authorize() throws -> LinearAuthorization {
        try LinearAuthorization(config: config, appCallback: appCallback)
    }

    /// Checks the reply, exchanges its code and saves the tokens.
    /// Throws `LinearSignInError`.
    public func complete(_ authorization: LinearAuthorization, callback: URL) async throws {
        let code = try authorization.code(from: callback)
        let tokens: OAuthTokens
        do {
            tokens = try await tokenClient.exchange(
                code: code,
                codeVerifier: authorization.pkce.verifier,
                redirectURI: authorization.redirectURI
            )
        } catch {
            throw LinearSignInError(exchangeError: error)
        }
        do {
            try await grants.save(tokens)
        } catch let error as LinearSignInError {
            throw error
        } catch {
            throw LinearSignInError.couldNotSave(Self.describe(error))
        }
    }

    static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}

public enum LinearSignInError: Error, Equatable, Sendable {
    /// The user closed the sign-in window.
    case cancelled
    /// The reply's `state` isn't the one this attempt sent.
    case stateMismatch
    /// The user chose not to authorize LinUI.
    case denied
    /// Linear answered with another OAuth error, described here.
    case authorizationFailed(String)
    /// The URL that ended the session is not a sign-in reply.
    case unexpectedCallback
    case missingCode
    /// The token endpoint refused the code (`invalid_grant`, …).
    case codeRejected(String?)
    case linearUnavailable(status: Int)
    case malformedTokenResponse
    case network(String)
    /// The tokens couldn't be written to the Keychain.
    case couldNotSave(String)
    /// Linear didn't say which workspace the new sign-in is for.
    case accountUnavailable(String)
    /// The development redirect's port is taken.
    case loopbackUnavailable(port: UInt16)
    /// The web authentication session failed to start or run.
    case webSessionFailed(String)
    case invalidConfiguration
    case alreadyInProgress

    init(exchangeError error: any Error) {
        switch error {
        case let error as LinearSignInError:
            self = error
        case let OAuthTokenError.rejected(_, code):
            self = .codeRejected(code)
        case let OAuthTokenError.unavailable(status):
            self = .linearUnavailable(status: status)
        case OAuthTokenError.malformedResponse:
            self = .malformedTokenResponse
        case is CancellationError:
            self = .cancelled
        default:
            self = .network(LinearSignIn.describe(error))
        }
    }
}

extension LinearSignInError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .cancelled:
            "Sign-in was cancelled."
        case .stateMismatch:
            "LinUI ignored a sign-in reply that didn't match its request. Sign in again."
        case .denied:
            "LinUI wasn't given access to Linear. To use it, sign in again and choose Authorize."
        case let .authorizationFailed(reason):
            "Linear couldn't complete the sign-in: \(reason)"
        case .unexpectedCallback, .missingCode:
            "Linear's reply had no sign-in code. Sign in again."
        case .codeRejected:
            "Linear didn't accept the sign-in code. Sign in again."
        case let .linearUnavailable(status):
            "Linear couldn't finish the sign-in (HTTP \(status)). Try again in a moment."
        case .malformedTokenResponse:
            "Linear sent a sign-in response LinUI couldn't read."
        case let .network(reason):
            "LinUI couldn't reach Linear to finish signing in. \(reason)"
        case let .couldNotSave(reason):
            "LinUI couldn't save the sign-in to the Keychain. \(reason)"
        case let .accountUnavailable(reason):
            "LinUI couldn't load the Linear workspace you signed in to. Sign in again. \(reason)"
        case let .loopbackUnavailable(port):
            "LinUI couldn't listen on localhost:\(port) for Linear's reply. Quit the app using that port and try again."
        case let .webSessionFailed(reason):
            "The sign-in window couldn't open. \(reason)"
        case .invalidConfiguration:
            "LinUI's OAuth configuration is invalid."
        case .alreadyInProgress:
            "A sign-in is already open."
        }
    }
}
