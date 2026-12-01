import Foundation
@testable import LinearAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private let start = Date(timeIntervalSince1970: 1_796_000_000)
private let stored = OAuthTokens(
    accessToken: "access-1",
    refreshToken: "refresh-1",
    expiresAt: start.addingTimeInterval(24 * 60 * 60)
)

private struct Harness {
    let clock: FakeClock
    let http: FakeHTTP
    let persistence: InMemoryTokenPersistence
    let store: TokenStore
    let api: AuthorizedTransport

    init(
        tokens: OAuthTokens? = stored,
        now: Date = start,
        refreshRetries: Int = 2,
        handler: @escaping FakeHTTP.Handler
    ) async throws {
        let journal = Locked<[String]>([])
        clock = FakeClock(now)
        http = FakeHTTP(journal: journal, handler: handler)
        persistence = InMemoryTokenPersistence(tokens, journal: journal)
        let clock = clock
        let client = OAuthTokenClient(clientID: "client-1", transport: http, now: { clock.now })
        store = TokenStore(
            persistence: persistence,
            client: client,
            now: { clock.now },
            refreshRetries: refreshRetries,
            sleep: { _ in }
        )
        api = AuthorizedTransport(tokenStore: store, base: http)
        try await store.restore()
    }

    var tokenRequests: [URLRequest] {
        http.requests(to: LinearEndpoint.token)
    }

    var graphQLRequests: [URLRequest] {
        http.requests(to: LinearEndpoint.graphql)
    }
}

private func graphQL() -> URLRequest {
    var request = URLRequest(url: LinearEndpoint.graphql)
    request.httpMethod = "POST"
    return request
}

/// GraphQL accepts only `validToken`; the token endpoint rotates to
/// access-2/refresh-2.
private func linear(validToken: String = "access-2", tokenGate: Gate? = nil) -> FakeHTTP.Handler {
    { request in
        if request.url == LinearEndpoint.token {
            await tokenGate?.wait()
            return (200, tokenResponse(access: "access-2", refresh: "refresh-2"))
        }
        if request.url == LinearEndpoint.revoke {
            return (200, "{}")
        }
        return request.bearerToken == validToken ? (200, #"{"data":{}}"#) : (401, #"{"errors":[]}"#)
    }
}

struct TokenRefreshTests {
    @Test func freshTokenIsUsedWithoutRefreshing() async throws {
        let harness = try await Harness(handler: linear(validToken: "access-1"))

        let (_, response) = try await harness.api.send(graphQL())

        #expect(response.statusCode == 200)
        #expect(harness.tokenRequests.isEmpty)
        #expect(harness.graphQLRequests.map(\.bearerToken) == ["access-1"])
    }

    @Test func concurrentRequestsNearExpiryShareOneRefresh() async throws {
        let gate = Gate()
        // Four minutes left: inside the five-minute leeway.
        let nearExpiry = stored.expiresAt.addingTimeInterval(-4 * 60)
        let harness = try await Harness(now: nearExpiry, handler: linear(tokenGate: gate))
        let api = harness.api

        let statuses = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0 ..< 20 {
                group.addTask { try await api.send(graphQL()).1.statusCode }
            }
            // Hold the refresh open until it has started and every caller had
            // the chance to reach the store, then let it finish.
            try await eventually { harness.tokenRequests.count == 1 }
            try await Task.sleep(for: .milliseconds(50))
            await gate.open()
            return try await group.reduce(into: []) { $0.append($1) }
        }

        #expect(statuses == Array(repeating: 200, count: 20))
        #expect(harness.tokenRequests.count == 1)
        #expect(harness.graphQLRequests.count == 20)
        #expect(harness.graphQLRequests.allSatisfy { $0.bearerToken == "access-2" })
        #expect(harness.persistence.saves.current == 1)
        #expect(harness.persistence.stored.current == OAuthTokens(
            accessToken: "access-2",
            refreshToken: "refresh-2",
            expiresAt: nearExpiry.addingTimeInterval(86400)
        ))
    }

    @Test func refreshRequestIsAPublicClientRefreshGrant() async throws {
        let harness = try await Harness(now: stored.expiresAt, handler: linear())

        _ = try await harness.store.accessToken()

        let request = try #require(harness.tokenRequests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.formFields == [
            "grant_type": "refresh_token",
            "refresh_token": "refresh-1",
            "client_id": "client-1",
        ])
    }

    @Test func unauthorizedResponseRefreshesOnceAndRetries() async throws {
        let harness = try await Harness(handler: linear())

        let (_, response) = try await harness.api.send(graphQL())

        #expect(response.statusCode == 200)
        #expect(harness.tokenRequests.count == 1)
        #expect(harness.graphQLRequests.map(\.bearerToken) == ["access-1", "access-2"])
    }

    @Test func concurrentUnauthorizedResponsesShareOneRefresh() async throws {
        let gate = Gate()
        let harness = try await Harness(handler: linear(tokenGate: gate))
        let api = harness.api

        let statuses = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0 ..< 10 {
                group.addTask { try await api.send(graphQL()).1.statusCode }
            }
            try await eventually { harness.tokenRequests.count == 1 }
            try await Task.sleep(for: .milliseconds(50))
            await gate.open()
            return try await group.reduce(into: []) { $0.append($1) }
        }

        #expect(statuses == Array(repeating: 200, count: 10))
        #expect(harness.tokenRequests.count == 1)
    }

    @Test func secondUnauthorizedIsReturnedWithoutAnotherRefresh() async throws {
        let harness = try await Harness(handler: linear(validToken: "nobody"))

        let (_, response) = try await harness.api.send(graphQL())

        #expect(response.statusCode == 401)
        #expect(harness.tokenRequests.count == 1)
        #expect(harness.graphQLRequests.count == 2)
    }

    @Test func lostRefreshResponseIsRetriedWithTheSameRefreshToken() async throws {
        let attempts = Locked(0)
        let harness = try await Harness(now: stored.expiresAt) { request in
            if request.url == LinearEndpoint.token {
                let attempt = attempts.withValue { value -> Int in
                    value += 1
                    return value
                }
                if attempt == 1 {
                    throw URLError(.networkConnectionLost)
                }
                if attempt == 2 {
                    return (502, "")
                }
                return (200, tokenResponse(access: "access-2", refresh: "refresh-2"))
            }
            return (200, "{}")
        }

        let token = try await harness.store.accessToken()

        #expect(token == "access-2")
        #expect(harness.tokenRequests.map { $0.formFields["refresh_token"] } == [
            "refresh-1", "refresh-1", "refresh-1",
        ])
        #expect(harness.persistence.stored.current?.refreshToken == "refresh-2")
    }

    @Test func refreshThatKeepsFailingKeepsTheTokensForTheNextTry() async throws {
        let harness = try await Harness(now: stored.expiresAt, refreshRetries: 1) { _ in
            throw URLError(.notConnectedToInternet)
        }

        await #expect(throws: URLError.self) { try await harness.store.accessToken() }

        #expect(harness.tokenRequests.count == 2)
        #expect(await harness.store.isSignedIn)
        #expect(harness.persistence.stored.current == stored)
    }

    @Test func rejectedRefreshTokenSignsOut() async throws {
        let harness = try await Harness(now: stored.expiresAt) { _ in
            (400, #"{"error":"invalid_grant"}"#)
        }
        var signOuts = harness.store.signOuts.makeAsyncIterator()

        await #expect(throws: TokenStoreError.signedOut) { try await harness.api.send(graphQL()) }

        #expect(await signOuts.next() == .refreshRejected)
        #expect(await !harness.store.isSignedIn)
        #expect(harness.persistence.stored.current == nil)
        #expect(harness.tokenRequests.count == 1)
        #expect(harness.graphQLRequests.isEmpty)
    }
}

struct TokenLifecycleTests {
    @Test func relaunchReusesStoredTokensWithoutNetwork() async throws {
        let persistence = InMemoryTokenPersistence(stored)
        let http = FakeHTTP(handler: linear(validToken: "access-1"))
        let client = OAuthTokenClient(clientID: "client-1", transport: http, now: { start })
        let relaunched = TokenStore(persistence: persistence, client: client, now: { start })

        #expect(try await relaunched.restore())
        #expect(try await relaunched.accessToken() == "access-1")
        #expect(http.requests.current.isEmpty)
    }

    @Test func noStoredTokensMeansSignedOut() async throws {
        let harness = try await Harness(tokens: nil, handler: linear())

        #expect(await !harness.store.isSignedIn)
        await #expect(throws: TokenStoreError.signedOut) { try await harness.store.accessToken() }
        #expect(harness.http.requests.current.isEmpty)
    }

    @Test func signInPersistsTheTokens() async throws {
        let harness = try await Harness(tokens: nil, handler: linear())

        try await harness.store.signIn(with: stored)

        #expect(harness.persistence.stored.current == stored)
        #expect(try await harness.store.accessToken() == "access-1")
    }

    @Test func signOutRevokesThenDeletesTheKeychainItem() async throws {
        let harness = try await Harness(handler: linear())
        var signOuts = harness.store.signOuts.makeAsyncIterator()

        let revoked = await harness.store.signOut()

        #expect(revoked)
        let revoke = try #require(harness.http.requests(to: LinearEndpoint.revoke).first)
        #expect(revoke.httpMethod == "POST")
        #expect(revoke.formFields == ["token": "refresh-1", "token_type_hint": "refresh_token"])
        #expect(harness.http.journal.current == ["/oauth/revoke", "keychain.delete"])
        #expect(harness.persistence.stored.current == nil)
        #expect(await signOuts.next() == .userRequested)
        await #expect(throws: TokenStoreError.signedOut) { try await harness.api.send(graphQL()) }
    }

    @Test func alreadyRevokedTokenStillSignsOut() async throws {
        let harness = try await Harness { _ in (400, #"{"error":"invalid_request"}"#) }

        #expect(await harness.store.signOut())
        #expect(harness.persistence.stored.current == nil)
    }

    @Test func offlineSignOutStillClearsLocalState() async throws {
        let harness = try await Harness { _ in throw URLError(.notConnectedToInternet) }

        let revoked = await harness.store.signOut()

        #expect(!revoked)
        #expect(harness.persistence.stored.current == nil)
        #expect(await !harness.store.isSignedIn)
    }

    @Test func refreshFinishingAfterSignOutIsDiscarded() async throws {
        let gate = Gate()
        let harness = try await Harness(now: stored.expiresAt, handler: linear(tokenGate: gate))
        let store = harness.store

        let pending = Task { try await store.accessToken() }
        try await eventually { harness.tokenRequests.count == 1 }
        await store.signOut()
        await gate.open()

        await #expect(throws: (any Error).self) { try await pending.value }
        #expect(harness.persistence.stored.current == nil)
        #expect(harness.persistence.saves.current == 0)
        #expect(await !store.isSignedIn)
    }
}

struct OAuthTokensTests {
    @Test func descriptionsNeverContainTheTokens() {
        var dumped = ""
        dump(stored, to: &dumped)
        let renderings = [
            "\(stored)",
            String(describing: stored),
            String(reflecting: stored),
            dumped,
            "\(Optional(stored) as Any)",
        ]
        for rendering in renderings {
            #expect(!rendering.contains("access-1"))
            #expect(!rendering.contains("refresh-1"))
        }
    }

    @Test func keychainDataRoundTrips() throws {
        let data = try stored.keychainData()
        #expect(try OAuthTokens(keychainData: data) == stored)
    }
}

struct TokenSaveFailureTests {
    @Test func failedRefreshSaveIsReportedAndKeepsTheTokensInMemory() async throws {
        let harness = try await Harness(now: stored.expiresAt, handler: linear())
        harness.persistence.failSaves.withValue { $0 = true }
        var statuses = harness.store.saveStatuses.makeAsyncIterator()

        let token = try await harness.store.accessToken()

        // The rotated pair is used, not silently treated as saved.
        #expect(token == "access-2")
        #expect(harness.persistence.stored.current == stored)
        let status = await harness.store.saveStatus
        guard case let .unsaved(reason) = status else {
            Issue.record("Expected an unsaved status, got \(status)")
            return
        }
        #expect(reason.contains("-25293"))
        #expect(await statuses.next() == status)
    }

    @Test func unsavedTokensAreWrittenOnALaterRequest() async throws {
        let harness = try await Harness(now: stored.expiresAt, handler: linear())
        harness.persistence.failSaves.withValue { $0 = true }
        _ = try await harness.store.accessToken()
        harness.persistence.failSaves.withValue { $0 = false }

        // Within the retry interval nothing is written.
        _ = try await harness.store.accessToken()
        #expect(harness.persistence.stored.current == stored)

        harness.clock.set(stored.expiresAt.addingTimeInterval(TokenStore.saveRetryInterval))
        #expect(try await harness.store.accessToken() == "access-2")

        #expect(harness.persistence.stored.current?.accessToken == "access-2")
        #expect(await harness.store.saveStatus == .saved)
        #expect(harness.tokenRequests.count == 1)
    }

    @Test func retrySaveWritesAtOnce() async throws {
        let harness = try await Harness(now: stored.expiresAt, handler: linear())
        harness.persistence.failSaves.withValue { $0 = true }
        _ = try await harness.store.accessToken()
        harness.persistence.failSaves.withValue { $0 = false }

        #expect(await harness.store.retrySave() == .saved)
        #expect(harness.persistence.stored.current?.refreshToken == "refresh-2")
    }

    @Test func failedSignInSaveThrowsAndKeepsTheUserSignedOut() async throws {
        let harness = try await Harness(tokens: nil, handler: linear())
        harness.persistence.failSaves.withValue { $0 = true }

        await #expect(throws: KeychainError.status(KeychainError.authFailed)) {
            try await harness.store.signIn(with: stored)
        }
        #expect(await harness.store.isSignedIn == false)
    }

    @Test func signOutClearsAnUnsavedStatus() async throws {
        let harness = try await Harness(now: stored.expiresAt, handler: linear())
        harness.persistence.failSaves.withValue { $0 = true }
        _ = try await harness.store.accessToken()

        await harness.store.signOut()

        #expect(await harness.store.saveStatus == .saved)
    }
}
