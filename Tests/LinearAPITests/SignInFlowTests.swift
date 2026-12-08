import Foundation
@testable import LinearAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

final class FakeLoopback: LoopbackListening {
    let events = Locked<[String]>([])
    let fails: Bool

    init(fails: Bool = false) {
        self.fails = fails
    }

    func start() throws {
        events.withValue { $0.append("start") }
        if fails {
            throw LoopbackServerError.cannotListen(port: 8787, errno: 48)
        }
    }

    func stop() {
        events.withValue { $0.append("stop") }
    }
}

private func reply(to attempt: LinearAuthorization, code: String = "code-1") -> URL {
    URL(string: "com.pmdroid.linui://oauth/callback?code=\(code)&state=\(attempt.state)")!
}

@MainActor
struct SignInFlowTests {
    private let http = FakeHTTP { _ in (200, tokenResponse(access: "access-1", refresh: "refresh-1")) }

    @Test func signInExchangesTheCodeAndStoresTheTokens() async throws {
        let loopback = FakeLoopback()
        let signIn = makeSignIn(http: http)
        let flow = LinearSignInFlow(signIn: signIn) { endpoint in
            #expect(endpoint == LoopbackEndpoint(port: 8787, path: "/oauth/callback"))
            return loopback
        }
        var opened: LinearAuthorization?
        try await flow.run { attempt in
            #expect(loopback.events.current == ["start"])
            opened = attempt
            return reply(to: attempt)
        }
        let attempt = try #require(opened)
        #expect(loopback.events.current == ["start", "stop"])
        #expect(try await signIn.tokenStore.accessToken() == "access-1")
        let exchange = try #require(http.requests.current.first)
        #expect(exchange.formFields["code_verifier"] == attempt.pkce.verifier)
        #expect(exchange.formFields["code"] == "code-1")
        #expect(!flow.isSigningIn)
    }

    @Test func cancelledSessionSignsNothingIn() async throws {
        let loopback = FakeLoopback()
        let signIn = makeSignIn(http: http)
        let flow = LinearSignInFlow(signIn: signIn) { _ in loopback }
        await #expect(throws: LinearSignInError.cancelled) {
            try await flow.run { _ in throw LinearSignInError.cancelled }
        }
        await #expect(throws: LinearSignInError.cancelled) {
            try await flow.run { _ in throw CancellationError() }
        }
        #expect(loopback.events.current == ["start", "stop", "start", "stop"])
        #expect(http.requests.current.isEmpty)
        #expect(await !signIn.tokenStore.isSignedIn)
    }

    @Test func forgedReplyIsRejected() async throws {
        let signIn = makeSignIn(http: http)
        let flow = LinearSignInFlow(signIn: signIn) { _ in FakeLoopback() }
        await #expect(throws: LinearSignInError.stateMismatch) {
            try await flow.run { _ in
                URL(string: "com.pmdroid.linui://oauth/callback?code=c&state=not-ours")!
            }
        }
        #expect(http.requests.current.isEmpty)
    }

    @Test func busyPortIsReportedBeforeTheWindowOpens() async throws {
        let flow = LinearSignInFlow(signIn: makeSignIn(http: http)) { _ in FakeLoopback(fails: true) }
        await #expect(throws: LinearSignInError.loopbackUnavailable(port: 8787)) {
            try await flow.run { _ in
                Issue.record("The web session must not open")
                throw LinearSignInError.cancelled
            }
        }
    }

    @Test func httpsRedirectNeedsNoListener() async throws {
        let signIn = makeSignIn(http: http, config: .production)
        let flow = LinearSignInFlow(signIn: signIn) { _ in
            Issue.record("No loopback listener for an https redirect")
            return FakeLoopback()
        }
        try await flow.run { attempt in
            #expect(attempt.route == .https(host: LinearRedirect.callbackHost, path: "/linear/callback"))
            return URL(string: "\(LinearRedirect.production.absoluteString)?code=c&state=\(attempt.state)")!
        }
        #expect(await signIn.tokenStore.isSignedIn)
    }

    /// The callback page forwarded the reply to the app scheme, and the app
    /// got it through `onOpenURL` while the web session was still open.
    @Test func forwardedReplyFinishesTheSignIn() async throws {
        let signIn = makeSignIn(http: http, config: .production)
        let flow = LinearSignInFlow(signIn: signIn)
        let forwarded = Locked<URL?>(nil)
        #expect(try !flow.receive(#require(URL(string: "com.pmdroid.linui://oauth/callback?code=c&state=s"))))
        try await flow.run { attempt in
            forwarded.withValue { $0 = reply(to: attempt, code: "forwarded") }
            // The session stays open until it is cancelled.
            try await Task.sleep(for: .seconds(30))
            throw LinearSignInError.cancelled
        } inBackground: {
            try await eventually { forwarded.current != nil }
            #expect(!flow.receive(URL(string: "linui://inbox/n-1")!))
            #expect(try flow.receive(#require(forwarded.current)))
        }
        #expect(http.requests.current.first?.formFields["code"] == "forwarded")
        #expect(await signIn.tokenStore.isSignedIn)
    }

    @Test func secondSignInWhileOneIsOpenIsRefused() async throws {
        let flow = LinearSignInFlow(signIn: makeSignIn(http: http)) { _ in FakeLoopback() }
        let opened = Locked(false)
        try await flow.run { attempt in
            opened.withValue { $0 = true }
            try await Task.sleep(for: .milliseconds(50))
            return reply(to: attempt)
        } inBackground: {
            try await eventually { opened.current }
            await #expect(throws: LinearSignInError.alreadyInProgress) {
                try await flow.run { _ in throw LinearSignInError.cancelled }
            }
        }
    }
}

extension LinearSignInFlow {
    /// Runs the sign-in while `other` acts on the flow, as the app does when
    /// a URL arrives during sign-in.
    func run(
        authenticate: @escaping Authenticate,
        inBackground other: @escaping @MainActor () async throws -> Void
    ) async throws {
        async let side: Void = other()
        try await run(authenticate: authenticate)
        try await side
    }
}

struct LoopbackRedirectTests {
    @Test func onlyLoopbackHTTPRedirectsGetAListener() {
        #expect(LoopbackRedirect.endpoint(for: "http://localhost:8787/oauth/callback")
            == LoopbackEndpoint(port: 8787, path: "/oauth/callback"))
        #expect(LoopbackRedirect.endpoint(for: "http://127.0.0.1:5555/callback")
            == LoopbackEndpoint(port: 5555, path: "/callback"))
        #expect(LoopbackRedirect.endpoint(for: "http://localhost/cb") == LoopbackEndpoint(
            port: 80,
            path: "/cb"
        ))
        #expect(LoopbackRedirect.endpoint(for: "https://localhost:8787/oauth/callback") == nil)
        #expect(LoopbackRedirect.endpoint(for: "http://example.com:8787/oauth/callback") == nil)
        #expect(LoopbackRedirect.endpoint(for: LinearRedirect.production.absoluteString) == nil)
    }

    @Test func callbackRequestIsForwardedToTheAppScheme() throws {
        let head = "GET /oauth/callback?code=a%2Bb&state=s-1&extra=x HTTP/1.1\r\nHost: localhost:8787\r\n\r\n"
        let url = try #require(LoopbackRedirect.forwardURL(forRequest: head, path: "/oauth/callback"))
        #expect(url.absoluteString == "com.pmdroid.linui://oauth/callback?code=a%2Bb&state=s-1")

        let response = try #require(String(
            bytes: LoopbackRedirect.response(forRequest: head, path: "/oauth/callback"),
            encoding: .utf8
        ))
        let lines = response.components(separatedBy: "\r\n")
        #expect(lines.first == "HTTP/1.1 302 Found")
        #expect(lines.contains("Location: com.pmdroid.linui://oauth/callback?code=a%2Bb&state=s-1"))
        #expect(lines.contains("Cache-Control: no-store"))
        #expect(lines.contains("Connection: close"))
    }

    @Test func otherRequestsGetNotFound() throws {
        for head in [
            "GET /favicon.ico HTTP/1.1\r\n\r\n",
            "GET /oauth/callback HTTP/1.1\r\n\r\n",
            "POST /oauth/callback?code=a&state=s HTTP/1.1\r\n\r\n",
            "GET /oauth/callback/x?code=a HTTP/1.1\r\n\r\n",
            "garbage",
        ] {
            let response = try #require(String(
                bytes: LoopbackRedirect.response(forRequest: head, path: "/oauth/callback"),
                encoding: .utf8
            ))
            #expect(response.hasPrefix("HTTP/1.1 404 Not Found\r\n"), "\(head)")
        }
    }

    @Test func serverAnswersTheBrowserOnLoopback() async throws {
        let server = LoopbackRedirectServer(endpoint: LoopbackEndpoint(port: 0, path: "/oauth/callback"))
        try server.start()
        let port = server.port
        #expect(port > 0)

        let (
            status,
            location
        ) =
            try await getWithoutRedirect("http://127.0.0.1:\(port)/oauth/callback?code=c1&state=s1")
        #expect(status == 302)
        #expect(location == "com.pmdroid.linui://oauth/callback?code=c1&state=s1")
        let (missing, _) = try await getWithoutRedirect("http://127.0.0.1:\(port)/favicon.ico")
        #expect(missing == 404)

        // A second listener can't take the port while the first holds it.
        let rival = LoopbackRedirectServer(endpoint: LoopbackEndpoint(port: port, path: "/oauth/callback"))
        #expect(throws: LoopbackServerError.self) {
            try rival.start()
        }

        server.stop()
        server.stop()
        // Stopped means the port is free for the next sign-in.
        let next = LoopbackRedirectServer(endpoint: LoopbackEndpoint(port: port, path: "/oauth/callback"))
        try next.start()
        next.stop()
    }

    /// The development sign-in end to end: Linear's redirect reaches the
    /// loopback listener, which sends the browser on to the app scheme.
    @MainActor
    @Test(arguments: [LinearRedirect.appFallback, LinearRedirect.agentsFallback])
    func developmentSignInGoesThroughTheLoopbackListener(appCallback: URL) async throws {
        let probe = LoopbackRedirectServer(endpoint: LoopbackEndpoint(port: 0, path: "/"))
        try probe.start()
        let port = probe.port
        probe.stop()

        var config = OAuthClientConfig.development
        config.linearRedirectURI = "http://127.0.0.1:\(port)/oauth/callback"
        let http = FakeHTTP { _ in (200, tokenResponse(access: "access-1", refresh: "refresh-1")) }
        var signIn = makeSignIn(http: http, config: config)
        signIn.appCallback = appCallback
        let flow = LinearSignInFlow(signIn: signIn)
        try await flow.run { attempt in
            let rival = LinearSignInFlow(signIn: makeSignIn(http: http, config: config))
            await #expect(throws: LinearSignInError.loopbackUnavailable(port: port)) {
                try await rival.run { _ in
                    Issue.record("The second browser session must not open")
                    throw LinearSignInError.cancelled
                }
            }
            // What Linear does after consent: redirect to redirect_uri.
            let redirect = "\(attempt.redirectURI)?code=dev-code&state=\(attempt.state)"
            let (status, location) = try await getWithoutRedirect(redirect)
            #expect(status == 302)
            #expect(location?.hasPrefix(appCallback.absoluteString + "?") == true)
            return try #require(location.flatMap(URL.init(string:)))
        }
        #expect(http.requests.current.first?.formFields["code"] == "dev-code")
        #expect(http.requests.current.first?.formFields["redirect_uri"] == config.linearRedirectURI)
        #expect(await signIn.tokenStore.isSignedIn)
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// GET that returns the status and `Location` instead of following redirects.
private func getWithoutRedirect(_ address: String) async throws -> (Int, String?) {
    let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let (_, response) = try await session.data(from: #require(URL(string: address)))
    let http = try #require(response as? HTTPURLResponse)
    return (http.statusCode, http.value(forHTTPHeaderField: "Location"))
}
