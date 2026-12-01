import Foundation
@testable import LinearAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private let fixedPKCE = PKCE(
    verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk",
    challenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
)

private func authorization(_ config: OAuthClientConfig = .development, state: String = "state-1") throws
    -> LinearAuthorization
{
    try LinearAuthorization(config: config, pkce: fixedPKCE, state: state)
}

private func callback(_ query: String, base: String = "com.pmdroid.linui://oauth/callback") -> URL {
    URL(string: "\(base)?\(query)")!
}

struct AuthorizeURLTests {
    @Test func generatedPKCEAndStateAreFreshEveryTime() {
        let first = PKCE.generate()
        let second = PKCE.generate()
        #expect(first.verifier != second.verifier)
        #expect(first.challenge != second.challenge)
        #expect(first.verifier.count == 43)

        let state = OAuthState.generate()
        #expect(state.count == 43)
        #expect(state != OAuthState.generate())
        #expect(state.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }

    @Test func newAttemptsUseNewSecrets() throws {
        let first = try LinearAuthorization(config: .development)
        let second = try LinearAuthorization(config: .development)
        #expect(first.state != second.state)
        #expect(first.pkce.verifier != second.pkce.verifier)
        #expect(first.pkce.challenge == PKCE.challenge(for: first.pkce.verifier))
    }

    @Test func authorizeURLCarriesTheChallengeAndState() throws {
        let attempt = try authorization()
        let components = try #require(URLComponents(url: attempt.url, resolvingAgainstBaseURL: false))
        let values = Dictionary(uniqueKeysWithValues: (components.queryItems ?? [])
            .map { ($0.name, $0.value) })

        #expect(components.scheme == "https")
        #expect(components.host == "linear.app")
        #expect(components.path == "/oauth/authorize")
        #expect(values["client_id"] == LinearOAuthApp.clientID)
        #expect(values["redirect_uri"] == "http://localhost:8787/oauth/callback")
        #expect(values["response_type"] == "code")
        #expect(values["scope"] == "read,write")
        #expect(values["state"] == "state-1")
        #expect(values["code_challenge"] == fixedPKCE.challenge)
        #expect(values["code_challenge_method"] == "S256")
        // The verifier stays in the app until the token exchange.
        #expect(values["code_verifier"] == nil)
        #expect(values["client_secret"] == nil)
        #expect(!attempt.url.absoluteString.contains(fixedPKCE.verifier))
    }

    @Test func developmentRedirectUsesTheLoopbackListenerAndAppScheme() throws {
        let attempt = try authorization(.development)
        #expect(attempt.route == .customScheme("com.pmdroid.linui"))
        #expect(attempt.loopback == LoopbackEndpoint(port: 8787, path: "/oauth/callback"))
    }

    @Test func productionRedirectIsCapturedOverHTTPS() throws {
        let attempt = try authorization(.production)
        #expect(attempt.route == .https(host: LinearRedirect.callbackHost, path: "/linear/callback"))
        #expect(attempt.loopback == nil)
    }
}

struct CallbackCheckTests {
    @Test func replyWithTheSameStateYieldsTheCode() throws {
        let attempt = try authorization()
        #expect(try attempt.code(from: callback("code=abc&state=state-1")) == "abc")
        // The loopback redirect itself, and the https page, are replies too.
        #expect(try attempt.code(from: callback(
            "code=abc&state=state-1",
            base: "http://localhost:8787/oauth/callback"
        ))
            == "abc")
        let production = try authorization(.production)
        let https = callback("state=state-1&code=xyz", base: LinearRedirect.production.absoluteString)
        #expect(try production.code(from: https) == "xyz")
    }

    @Test func mismatchedOrMissingStateIsRejected() throws {
        let attempt = try authorization()
        #expect(throws: LinearSignInError.stateMismatch) {
            try attempt.code(from: callback("code=abc&state=someone-else"))
        }
        #expect(throws: LinearSignInError.stateMismatch) {
            try attempt.code(from: callback("code=abc"))
        }
        #expect(throws: LinearSignInError.stateMismatch) {
            try attempt.code(from: callback("code=abc&state="))
        }
        // An error with a foreign state is not ours to report either.
        #expect(throws: LinearSignInError.stateMismatch) {
            try attempt.code(from: callback("error=access_denied&state=other"))
        }
    }

    @Test func deniedAndOtherErrorsAreReported() throws {
        let attempt = try authorization()
        #expect(throws: LinearSignInError.denied) {
            try attempt.code(from: callback("error=access_denied&state=state-1"))
        }
        #expect(throws: LinearSignInError.authorizationFailed("Scope not allowed")) {
            try attempt
                .code(
                    from: callback(
                        "error=invalid_scope&error_description=Scope%20not%20allowed&state=state-1"
                    )
                )
        }
        #expect(throws: LinearSignInError.authorizationFailed("server_error")) {
            try attempt.code(from: callback("error=server_error"))
        }
    }

    @Test func otherURLsAndEmptyRepliesAreNotCodes() throws {
        let attempt = try authorization()
        #expect(throws: LinearSignInError.missingCode) {
            try attempt.code(from: callback("state=state-1"))
        }
        #expect(throws: LinearSignInError.unexpectedCallback) {
            try attempt.code(from: callback("code=abc&state=state-1", base: "linui://inbox"))
        }
        #expect(throws: LinearSignInError.unexpectedCallback) {
            try attempt.code(from: callback(
                "code=abc&state=state-1",
                base: "http://localhost:9999/oauth/callback"
            ))
        }
        #expect(throws: LinearSignInError.unexpectedCallback) {
            try attempt.code(from: #require(URL(string: "com.pmdroid.linui://oauth/callback")))
        }
    }

    @Test func messagesAreReadable() {
        #expect(LinearSignInError.cancelled.localizedDescription == "Sign-in was cancelled.")
        #expect(LinearSignInError.stateMismatch.localizedDescription.contains("didn't match"))
        #expect(LinearSignInError.loopbackUnavailable(port: 8787).localizedDescription
            .contains("localhost:8787"))
    }
}

struct CodeExchangeTests {
    @Test func exchangeIsAPublicClientCodeGrant() async throws {
        let http = FakeHTTP { _ in (
            200,
            tokenResponse(access: "access-1", refresh: "refresh-1", expiresIn: 3600)
        ) }
        let issued = Date(timeIntervalSince1970: 1_800_000_000)
        let client = OAuthTokenClient(clientID: "client-1", transport: http, now: { issued })
        let tokens = try await client.exchange(
            code: "code 1",
            codeVerifier: fixedPKCE.verifier,
            redirectURI: "http://localhost:8787/oauth/callback"
        )
        #expect(tokens == OAuthTokens(
            accessToken: "access-1",
            refreshToken: "refresh-1",
            expiresAt: issued.addingTimeInterval(3600)
        ))

        let request = try #require(http.requests.current.first)
        #expect(request.url == LinearEndpoint.token)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.formFields == [
            "grant_type": "authorization_code",
            "code": "code 1",
            "redirect_uri": "http://localhost:8787/oauth/callback",
            "client_id": "client-1",
            "code_verifier": fixedPKCE.verifier,
        ])
        let body = try #require(request.httpBody.flatMap { String(bytes: $0, encoding: .utf8) })
        #expect(body.contains("redirect_uri=http%3A%2F%2Flocalhost%3A8787%2Foauth%2Fcallback"))
        #expect(!body.contains("client_secret"))
    }

    @Test func refusedCodeIsReported() async throws {
        let http = FakeHTTP { _ in (400, #"{"error":"invalid_grant"}"#) }
        let signIn = makeSignIn(http: http)
        let attempt = try signIn.authorize()
        await #expect(throws: LinearSignInError.codeRejected("invalid_grant")) {
            try await signIn.complete(attempt, callback: callback("code=c&state=\(attempt.state)"))
        }
        #expect(await !signIn.tokenStore.isSignedIn)
    }

    @Test func mismatchedStateNeverReachesTheTokenEndpoint() async throws {
        let http = FakeHTTP { _ in (200, tokenResponse(access: "a", refresh: "r")) }
        let signIn = makeSignIn(http: http)
        let attempt = try signIn.authorize()
        await #expect(throws: LinearSignInError.stateMismatch) {
            try await signIn.complete(attempt, callback: callback("code=c&state=forged"))
        }
        #expect(http.requests.current.isEmpty)
        #expect(await !signIn.tokenStore.isSignedIn)
    }
}

func makeSignIn(
    http: FakeHTTP,
    config: OAuthClientConfig = .development,
    persistence: InMemoryTokenPersistence = InMemoryTokenPersistence()
) -> LinearSignIn {
    let client = OAuthTokenClient(clientID: config.linearClientID, transport: http)
    return LinearSignIn(
        config: config,
        tokenClient: client,
        tokenStore: TokenStore(persistence: persistence, client: client)
    )
}

extension LinearSignIn {
    /// The store `makeSignIn` saves into.
    var tokenStore: TokenStore {
        // swiftlint:disable:next force_cast
        grants as! TokenStore
    }
}
