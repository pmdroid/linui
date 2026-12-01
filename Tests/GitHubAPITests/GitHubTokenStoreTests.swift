import Foundation
@testable import GitHubAPI
import LinearAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private let start = Date(timeIntervalSince1970: 1_796_000_000)
private let pullFiles = GitHubEndpoint.apiBase
    .appendingPathComponent("repos/northwind/atlas-sync/pulls/1287/files")

private func expiring(
    access: String = "ghu_1",
    refresh: String = "ghr_1",
    expiresAt: Date = start.addingTimeInterval(8 * 60 * 60)
) -> GitHubCredential {
    GitHubCredential(
        tokens: GitHubTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: expiresAt,
            refreshTokenExpiresAt: start.addingTimeInterval(15_897_600)
        ),
        account: reviewer
    )
}

private struct Harness {
    let clock: FakeClock
    let http: FakeHTTP
    let persistence: InMemoryCredentialPersistence
    let store: GitHubTokenStore
    let api: GitHubAuthorizedTransport

    init(credential: GitHubCredential? = expiring(), handler: @escaping FakeHTTP.Handler) async throws {
        clock = FakeClock(start)
        http = FakeHTTP(handler: handler)
        persistence = InMemoryCredentialPersistence(credential)
        let clock = clock
        let client = GitHubAuthClient(clientID: "Iv23-client", transport: http, now: { clock.now })
        store = GitHubTokenStore(persistence: persistence, client: client, now: { clock.now })
        api = GitHubAuthorizedTransport(tokenStore: store, base: http)
        try await store.restore()
    }

    var refreshRequests: [URLRequest] {
        http.requests(to: GitHubAuthEndpoint.accessToken)
    }

    var apiRequests: [URLRequest] {
        http.requests(to: pullFiles)
    }
}

/// The API accepts only `validToken`; the token endpoint rotates to
/// ghu_2/ghr_2.
private func github(validToken: String = "ghu_2", refreshGate: Gate? = nil) -> FakeHTTP.Handler {
    { request in
        if request.url == GitHubAuthEndpoint.accessToken {
            await refreshGate?.wait()
            return (200, GitHubWire.tokens(access: "ghu_2", refresh: "ghr_2"))
        }
        return request.bearerToken == validToken ? (200, "[]") : (401, #"{"message":"Bad credentials"}"#)
    }
}

struct GitHubTokenStoreTests {
    @Test func notConnectedByDefault() async throws {
        let harness = try await Harness(credential: nil, handler: github())

        #expect(await harness.store.account == nil)
        await #expect(throws: GitHubTokenStoreError.notConnected) {
            try await harness.api.send(URLRequest(url: pullFiles))
        }
        #expect(harness.http.requests.current.isEmpty)
    }

    @Test func freshTokenIsSentWithRESTHeaders() async throws {
        let harness = try await Harness(handler: github(validToken: "ghu_1"))

        let (_, response) = try await harness.api.send(URLRequest(url: pullFiles))

        #expect(response.statusCode == 200)
        #expect(harness.refreshRequests.isEmpty)
        let request = try #require(harness.apiRequests.first)
        #expect(request.bearerToken == "ghu_1")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
    }

    @Test func callerAcceptHeaderIsKept() async throws {
        let harness = try await Harness(handler: github(validToken: "ghu_1"))
        var request = URLRequest(url: pullFiles)
        request.setValue(GitHubEndpoint.diffAccept, forHTTPHeaderField: "Accept")

        _ = try await harness.api.send(request)

        let sent = try #require(harness.apiRequests.first)
        #expect(sent.value(forHTTPHeaderField: "Accept") == "application/vnd.github.diff")
    }

    @Test func tokenNearExpiryIsRefreshedFirstAndSaved() async throws {
        let harness = try await Harness(handler: github())
        harness.clock.advance(by: 8 * 60 * 60 - 60)

        let (_, response) = try await harness.api.send(URLRequest(url: pullFiles))

        #expect(response.statusCode == 200)
        #expect(harness.refreshRequests.count == 1)
        #expect(harness.apiRequests.map(\.bearerToken) == ["ghu_2"])
        let saved = try #require(harness.persistence.stored.current)
        #expect(saved.tokens.accessToken == "ghu_2")
        #expect(saved.tokens.refreshToken == "ghr_2")
        #expect(saved.account == reviewer)
    }

    @Test func unauthorizedTriggersOneRefreshAndRetry() async throws {
        let harness = try await Harness(handler: github())

        let (_, response) = try await harness.api.send(URLRequest(url: pullFiles))

        #expect(response.statusCode == 200)
        #expect(harness.refreshRequests.count == 1)
        #expect(harness.apiRequests.map(\.bearerToken) == ["ghu_1", "ghu_2"])
    }

    @Test func concurrentRequestsShareOneRefresh() async throws {
        let gate = Gate()
        let harness = try await Harness(handler: github(refreshGate: gate))
        harness.clock.advance(by: 8 * 60 * 60)

        async let first = harness.api.send(URLRequest(url: pullFiles))
        async let second = harness.api.send(URLRequest(url: pullFiles))
        try await eventually { !harness.refreshRequests.isEmpty }
        await gate.open()
        let statuses = try await [first.1.statusCode, second.1.statusCode]

        #expect(statuses == [200, 200])
        #expect(harness.refreshRequests.count == 1)
    }

    @Test func rejectedRefreshTokenEndsTheSession() async throws {
        let harness = try await Harness { request in
            request.url == GitHubAuthEndpoint.accessToken
                ? (200, GitHubWire.error("bad_refresh_token"))
                : (401, "{}")
        }
        var events = harness.store.signOuts.makeAsyncIterator()

        await #expect(throws: GitHubTokenStoreError.notConnected) {
            try await harness.api.send(URLRequest(url: pullFiles))
        }

        #expect(await events.next() == .sessionEnded)
        #expect(harness.persistence.stored.current == nil)
        #expect(await harness.store.account == nil)
    }

    @Test func transientRefreshFailureKeepsTheCredential() async throws {
        let harness = try await Harness { request in
            request.url == GitHubAuthEndpoint.accessToken ? (502, "Bad Gateway") : (401, "{}")
        }

        await #expect(throws: GitHubAuthError.unavailable(status: 502)) {
            try await harness.api.send(URLRequest(url: pullFiles))
        }

        #expect(harness.persistence.stored.current == expiring())
        #expect(await harness.store.account == reviewer)
    }

    @Test func revokedNonExpiringTokenEndsTheSessionWithoutRefreshing() async throws {
        let forever = GitHubCredential(tokens: GitHubTokens(accessToken: "ghu_forever"), account: reviewer)
        let harness = try await Harness(credential: forever, handler: github())
        var events = harness.store.signOuts.makeAsyncIterator()

        await #expect(throws: GitHubTokenStoreError.notConnected) {
            try await harness.api.send(URLRequest(url: pullFiles))
        }

        #expect(harness.refreshRequests.isEmpty)
        #expect(await events.next() == .sessionEnded)
        #expect(harness.persistence.stored.current == nil)
    }

    @Test func nonExpiringTokenIsNeverRefreshed() async throws {
        let forever = GitHubCredential(tokens: GitHubTokens(accessToken: "ghu_forever"), account: reviewer)
        let harness = try await Harness(credential: forever, handler: github(validToken: "ghu_forever"))
        harness.clock.advance(by: 365 * 24 * 60 * 60)

        let (_, response) = try await harness.api.send(URLRequest(url: pullFiles))

        #expect(response.statusCode == 200)
        #expect(harness.refreshRequests.isEmpty)
    }

    @Test func restoreDropsACredentialWhoseRefreshTokenExpired() async throws {
        let persistence = InMemoryCredentialPersistence(expiring())
        let http = FakeHTTP(handler: github())
        let later = start.addingTimeInterval(15_897_600 + 1)
        let client = GitHubAuthClient(clientID: "Iv23-client", transport: http, now: { later })
        let store = GitHubTokenStore(persistence: persistence, client: client, now: { later })

        let account = try await store.restore()

        #expect(account == nil)
        #expect(persistence.stored.current == nil)
        #expect(http.requests.current.isEmpty)
    }

    @Test func signOutDeletesOnlyTheGitHubItem() async throws {
        let harness = try await Harness(handler: github())
        var events = harness.store.signOuts.makeAsyncIterator()

        await harness.store.signOut()

        #expect(await events.next() == .userRequested)
        #expect(harness.persistence.stored.current == nil)
        #expect(harness.persistence.deletes.current == 1)
        #expect(harness.http.requests.current.isEmpty)
        await #expect(throws: GitHubTokenStoreError.notConnected) {
            try await harness.store.accessToken()
        }
    }

    @Test func signInSavesTheCredential() async throws {
        let harness = try await Harness(credential: nil, handler: github())

        try await harness.store.signIn(with: expiring())

        #expect(await harness.store.account == reviewer)
        #expect(harness.persistence.stored.current == expiring())
        #expect(try await harness.store.accessToken() == "ghu_1")
    }
}

struct GitHubTokenSaveFailureTests {
    @Test func failedRefreshSaveIsReportedAndRetried() async throws {
        let harness = try await Harness(handler: github())
        harness.clock.advance(by: 8 * 60 * 60)
        harness.persistence.failSaves.withValue { $0 = true }
        var statuses = harness.store.saveStatuses.makeAsyncIterator()

        let (_, response) = try await harness.api.send(URLRequest(url: pullFiles))

        // GitHub spent the old refresh token, so the new one is used even
        // though the Keychain still has the old credential.
        #expect(response.statusCode == 200)
        #expect(harness.persistence.stored.current == expiring())
        let status = await harness.store.saveStatus
        guard case let .unsaved(reason) = status else {
            Issue.record("Expected an unsaved status, got \(status)")
            return
        }
        #expect(reason.contains("-25293"))
        #expect(await statuses.next() == status)

        harness.persistence.failSaves.withValue { $0 = false }
        harness.clock.advance(by: GitHubTokenStore.saveRetryInterval)
        _ = try await harness.store.accessToken()

        #expect(harness.persistence.stored.current?.tokens.refreshToken == "ghr_2")
        #expect(await harness.store.saveStatus == .saved)
        #expect(await statuses.next() == .saved)
    }
}
