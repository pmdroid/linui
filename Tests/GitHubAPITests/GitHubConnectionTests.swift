import Foundation
@testable import GitHubAPI
import LinearAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private let start = Date(timeIntervalSince1970: 1_796_000_000)

@MainActor
private struct Harness {
    let http: FakeHTTP
    let persistence: InMemoryCredentialPersistence
    let connection: GitHubConnection

    /// `poll` answers each token poll; the device code and `/user` calls
    /// always succeed. Polls don't wait.
    init(
        clientID: String = "Iv23-client",
        stored: GitHubCredential? = nil,
        failSaves: Bool = false,
        poll: @escaping @Sendable () async -> (Int, String) = {
            (200, GitHubWire.tokens(access: "ghu_1", refresh: "ghr_1"))
        }
    ) {
        http = FakeHTTP { request in
            switch request.url {
            case GitHubAuthEndpoint.deviceCode:
                (200, GitHubWire.deviceCode)
            case GitHubAuthEndpoint.accessToken:
                await poll()
            default:
                (200, GitHubWire.user)
            }
        }
        persistence = InMemoryCredentialPersistence(stored, failSaves: failSaves)
        let client = GitHubAuthClient(
            clientID: clientID,
            transport: http,
            now: { start },
            sleep: { _ in await Task.yield() }
        )
        let store = GitHubTokenStore(persistence: persistence, client: client, now: { start })
        connection = GitHubConnection(client: client, tokenStore: store)
    }
}

@MainActor
struct GitHubConnectionTests {
    @Test func startsDisconnectedWithoutASavedCredential() async throws {
        let harness = Harness()
        let running = Task { await harness.connection.run() }
        defer { running.cancel() }

        try await eventually { await harness.connection.state == .disconnected }
        #expect(harness.connection.account == nil)
        #expect(harness.connection.isConfigured)
    }

    @Test func restoresASavedAccountWithoutNetwork() async throws {
        let saved = GitHubCredential(tokens: GitHubTokens(accessToken: "ghu_1"), account: reviewer)
        let harness = Harness(stored: saved)
        let running = Task { await harness.connection.run() }
        defer { running.cancel() }

        try await eventually { await harness.connection.state == .connected(reviewer) }
        #expect(harness.http.requests.current.isEmpty)
    }

    @Test func deviceFlowConnectsAndSavesTheCredential() async throws {
        let gate = Gate()
        let harness = Harness {
            await gate.wait()
            return (200, GitHubWire.tokens(access: "ghu_1", refresh: "ghr_1"))
        }

        harness.connection.connect()
        try await eventually {
            if case .awaitingUser = await harness.connection.state {
                return true
            }
            return false
        }
        guard case let .awaitingUser(authorization) = harness.connection.state else {
            Issue.record("Expected the device code")
            return
        }
        #expect(authorization.userCode == "WDJB-MJHT")
        #expect(harness.connection.isConnecting)
        await gate.open()

        try await eventually { await harness.connection.state == .connected(reviewer) }
        let saved = try #require(harness.persistence.stored.current)
        #expect(saved.account == reviewer)
        #expect(saved.tokens.accessToken == "ghu_1")
        #expect(harness.connection.notice == nil)
    }

    @Test func declinedSignInShowsANotice() async throws {
        let harness = Harness { (200, GitHubWire.error("access_denied")) }

        harness.connection.connect()

        try await eventually { await harness.connection.notice != nil }
        #expect(harness.connection.state == .disconnected)
        #expect(harness.connection.notice == "GitHub sign-in was cancelled.")
        #expect(harness.persistence.stored.current == nil)
    }

    @Test func keychainFailureIsReported() async throws {
        let harness = Harness(failSaves: true)

        harness.connection.connect()

        try await eventually { await harness.connection.notice != nil }
        #expect(harness.connection.state == .disconnected)
        #expect(harness.connection.notice?.contains("Keychain") == true)
        // The Keychain status is part of the message, not dropped.
        #expect(harness.connection.notice?.contains("-25293") == true)
    }

    @Test func cancelStopsPollingAndReturnsToThePrompt() async throws {
        let harness = Harness { (200, GitHubWire.error("authorization_pending")) }

        harness.connection.connect()
        try await eventually { !harness.http.requests(to: GitHubAuthEndpoint.accessToken).isEmpty }
        harness.connection.cancelConnect()
        let pollsAtCancel = harness.http.requests(to: GitHubAuthEndpoint.accessToken).count
        for _ in 0 ..< 20 {
            await Task.yield()
        }

        #expect(harness.connection.state == .disconnected)
        #expect(harness.connection.notice == nil)
        #expect(harness.http.requests(to: GitHubAuthEndpoint.accessToken).count <= pollsAtCancel + 1)
    }

    @Test func placeholderClientIDCannotConnect() {
        let harness = Harness(clientID: "YOUR_GITHUB_CLIENT_ID")

        harness.connection.connect()

        #expect(!harness.connection.isConfigured)
        #expect(harness.connection.notice == GitHubConnection.notConfiguredNotice)
        #expect(harness.http.requests.current.isEmpty)
    }

    @Test func signOutForgetsTheAccount() async throws {
        let saved = GitHubCredential(tokens: GitHubTokens(accessToken: "ghu_1"), account: reviewer)
        let harness = Harness(stored: saved)
        let running = Task { await harness.connection.run() }
        defer { running.cancel() }
        try await eventually { await harness.connection.state == .connected(reviewer) }

        await harness.connection.signOut()

        #expect(harness.connection.state == .disconnected)
        #expect(harness.connection.notice == nil)
        #expect(harness.persistence.stored.current == nil)
    }

    @Test func endedSessionReturnsToThePromptWithANotice() async throws {
        let saved = GitHubCredential(tokens: GitHubTokens(accessToken: "ghu_1"), account: reviewer)
        let harness = Harness(stored: saved)
        let running = Task { await harness.connection.run() }
        defer { running.cancel() }
        try await eventually { await harness.connection.state == .connected(reviewer) }

        // The API refuses the non-expiring token: it was revoked on github.com.
        _ = try? await harness.connection.tokenStore.accessToken(replacingRejected: "ghu_1")

        try await eventually { await harness.connection.state == .disconnected }
        #expect(harness.connection.notice?.contains("session ended") == true)
    }
}

@MainActor
struct GitHubConnectionSaveWarningTests {
    @Test func failedRefreshSaveShowsAWarningUntilASaveWorks() async throws {
        let stored = GitHubCredential(
            tokens: GitHubTokens(
                accessToken: "ghu_1",
                refreshToken: "ghr_1",
                expiresAt: start,
                refreshTokenExpiresAt: start.addingTimeInterval(15_897_600)
            ),
            account: reviewer
        )
        let harness = Harness(stored: stored) {
            (200, GitHubWire.tokens(access: "ghu_2", refresh: "ghr_2"))
        }
        let running = Task { await harness.connection.run() }
        defer { running.cancel() }
        try await eventually { await harness.connection.account == reviewer }
        harness.persistence.failSaves.withValue { $0 = true }

        _ = try await harness.connection.tokenStore.accessToken()

        try await eventually { await harness.connection.saveWarning != nil }
        #expect(harness.connection.saveWarning?.contains("-25293") == true)
        #expect(harness.connection.state == .connected(reviewer))

        harness.persistence.failSaves.withValue { $0 = false }
        await harness.connection.retrySave()

        #expect(harness.connection.saveWarning == nil)
        #expect(harness.persistence.stored.current?.tokens.accessToken == "ghu_2")
    }
}
