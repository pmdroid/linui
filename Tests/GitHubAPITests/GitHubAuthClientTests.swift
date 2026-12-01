import Foundation
@testable import GitHubAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private let start = Date(timeIntervalSince1970: 1_796_000_000)

/// A client whose `sleep` advances the fake clock instead of waiting, and
/// records each wait.
private func makeClient(
    clock: FakeClock,
    http: FakeHTTP,
    sleeps: Locked<[Int]> = Locked([])
) -> GitHubAuthClient {
    GitHubAuthClient(
        clientID: "Iv23-client",
        transport: http,
        now: { clock.now },
        sleep: { duration in
            let seconds = Int(duration.components.seconds)
            sleeps.withValue { $0.append(seconds) }
            clock.advance(by: TimeInterval(seconds))
        }
    )
}

struct GitHubDeviceFlowTests {
    @Test func requestsADeviceCodeWithTheClientIDOnly() async throws {
        let clock = FakeClock(start)
        let http = FakeHTTP { _ in (200, GitHubWire.deviceCode) }
        let client = makeClient(clock: clock, http: http)

        let authorization = try await client.requestDeviceCode()

        #expect(authorization.userCode == "WDJB-MJHT")
        #expect(authorization.verificationURI.absoluteString == "https://github.com/login/device")
        #expect(authorization.interval == 5)
        #expect(authorization.expiresAt == start.addingTimeInterval(900))
        #expect(!"\(authorization)".contains("device-1"))
        let request = try #require(http.requests.current.first)
        #expect(request.url == GitHubAuthEndpoint.deviceCode)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.formFields == ["client_id": "Iv23-client"])
    }

    @Test func pollsUntilApprovedAndBacksOffOnSlowDown() async throws {
        let clock = FakeClock(start)
        let polls = Locked(0)
        let http = FakeHTTP { request in
            if request.url == GitHubAuthEndpoint.deviceCode {
                return (200, GitHubWire.deviceCode)
            }
            let poll = polls.withValue { count -> Int in
                count += 1
                return count
            }
            switch poll {
            case 1: return (200, GitHubWire.error("authorization_pending"))
            case 2: return (200, GitHubWire.error("slow_down"))
            case 3: return (502, "Bad Gateway")
            default: return (200, GitHubWire.tokens(access: "ghu_1", refresh: "ghr_1"))
            }
        }
        let sleeps = Locked<[Int]>([])
        let client = makeClient(clock: clock, http: http, sleeps: sleeps)

        let authorization = try await client.requestDeviceCode()
        let tokens = try await client.pollForTokens(authorization)

        #expect(tokens.accessToken == "ghu_1")
        #expect(tokens.refreshToken == "ghr_1")
        // Every poll waits first; slow_down adds 5 seconds from then on.
        #expect(sleeps.current == [5, 5, 10, 10])
        let issuedAt = start.addingTimeInterval(30)
        #expect(tokens.expiresAt == issuedAt.addingTimeInterval(28800))
        #expect(tokens.refreshTokenExpiresAt == issuedAt.addingTimeInterval(15_897_600))
        let poll = try #require(http.requests(to: GitHubAuthEndpoint.accessToken).last)
        #expect(poll.formFields == [
            "client_id": "Iv23-client",
            "device_code": "device-1",
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
        ])
        #expect(poll.formFields["client_secret"] == nil)
    }

    @Test func nonExpiringTokenHasNoExpiry() async throws {
        let clock = FakeClock(start)
        let http = FakeHTTP { request in
            request.url == GitHubAuthEndpoint.deviceCode
                ? (200, GitHubWire.deviceCode)
                : (200, GitHubWire.tokens(access: "ghu_forever"))
        }
        let client = makeClient(clock: clock, http: http)

        let tokens = try await client.pollForTokens(client.requestDeviceCode())

        #expect(tokens == GitHubTokens(accessToken: "ghu_forever"))
    }

    @Test(arguments: [
        ("access_denied", GitHubAuthError.accessDenied),
        ("expired_token", .codeExpired),
        ("device_flow_disabled", .deviceFlowDisabled),
        ("incorrect_client_credentials", .incorrectClientCredentials),
        ("incorrect_device_code", .oauth(code: "incorrect_device_code")),
    ])
    func terminalPollErrorsStopPolling(code: String, expected: GitHubAuthError) async throws {
        let clock = FakeClock(start)
        let http = FakeHTTP { request in
            request.url == GitHubAuthEndpoint.deviceCode
                ? (200, GitHubWire.deviceCode)
                : (200, GitHubWire.error(code))
        }
        let client = makeClient(clock: clock, http: http)
        let authorization = try await client.requestDeviceCode()

        await #expect(throws: expected) {
            try await client.pollForTokens(authorization)
        }
        #expect(http.requests(to: GitHubAuthEndpoint.accessToken).count == 1)
    }

    @Test func stopsWhenTheCodeExpiresWithoutAnAnswer() async throws {
        let clock = FakeClock(start)
        let http = FakeHTTP { request in
            request.url == GitHubAuthEndpoint.deviceCode
                ? (200, GitHubWire.deviceCode)
                : (200, GitHubWire.error("authorization_pending"))
        }
        let client = makeClient(clock: clock, http: http)
        let authorization = try await client.requestDeviceCode()

        await #expect(throws: GitHubAuthError.codeExpired) {
            try await client.pollForTokens(authorization)
        }
        // 900 s at one poll per 5 s, and none after the deadline.
        #expect(http.requests(to: GitHubAuthEndpoint.accessToken).count == 179)
    }

    @Test func deviceCodeErrorsAreReported() async {
        let clock = FakeClock(start)
        let http = FakeHTTP { _ in (200, GitHubWire.error("device_flow_disabled")) }
        let client = makeClient(clock: clock, http: http)

        await #expect(throws: GitHubAuthError.deviceFlowDisabled) {
            try await client.requestDeviceCode()
        }
    }

    @Test func cancellingStopsPolling() async throws {
        let http = FakeHTTP { request in
            request.url == GitHubAuthEndpoint.deviceCode
                ? (200, GitHubWire.deviceCode)
                : (200, GitHubWire.error("authorization_pending"))
        }
        let client = GitHubAuthClient(clientID: "Iv23-client", transport: http, sleep: { _ in
            try await Task.sleep(for: .milliseconds(1))
        })
        let authorization = try await client.requestDeviceCode()
        let polling = Task { try await client.pollForTokens(authorization) }
        try await eventually { http.requests(to: GitHubAuthEndpoint.accessToken).count >= 2 }

        polling.cancel()

        await #expect(throws: CancellationError.self) {
            try await polling.value
        }
    }
}

struct GitHubRefreshAndUserTests {
    @Test func refreshSendsNoClientSecret() async throws {
        let clock = FakeClock(start)
        let http = FakeHTTP { _ in (200, GitHubWire.tokens(access: "ghu_2", refresh: "ghr_2")) }
        let client = makeClient(clock: clock, http: http)

        let tokens = try await client.refresh(using: "ghr_1")

        #expect(tokens.accessToken == "ghu_2")
        #expect(tokens.refreshToken == "ghr_2")
        let request = try #require(http.requests.current.first)
        #expect(request.url == GitHubAuthEndpoint.accessToken)
        #expect(request.formFields == [
            "client_id": "Iv23-client",
            "grant_type": "refresh_token",
            "refresh_token": "ghr_1",
        ])
    }

    @Test func badRefreshTokenIsRejected() async {
        let clock = FakeClock(start)
        let http = FakeHTTP { _ in (200, GitHubWire.error("bad_refresh_token")) }
        let client = makeClient(clock: clock, http: http)

        await #expect(throws: GitHubAuthError.refreshRejected) {
            try await client.refresh(using: "ghr_spent")
        }
    }

    @Test func serverErrorDuringRefreshIsUnavailable() async {
        let clock = FakeClock(start)
        let http = FakeHTTP { _ in (503, "Service Unavailable") }
        let client = makeClient(clock: clock, http: http)

        await #expect(throws: GitHubAuthError.unavailable(status: 503)) {
            try await client.refresh(using: "ghr_1")
        }
    }

    @Test func fetchesTheAccountWithRESTHeaders() async throws {
        let clock = FakeClock(start)
        let http = FakeHTTP { _ in (200, GitHubWire.user) }
        let client = makeClient(clock: clock, http: http)

        let account = try await client.fetchAccount(accessToken: "ghu_1")

        #expect(account == reviewer)
        #expect(account.displayName == "Octo Reviewer")
        let request = try #require(http.requests.current.first)
        #expect(request.url == GitHubAuthEndpoint.user)
        #expect(request.bearerToken == "ghu_1")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
    }

    @Test func rejectedTokenWhenFetchingTheAccount() async {
        let clock = FakeClock(start)
        let http = FakeHTTP { _ in (401, #"{"message":"Bad credentials"}"#) }
        let client = makeClient(clock: clock, http: http)

        await #expect(throws: GitHubAuthError.unauthorized) {
            try await client.fetchAccount(accessToken: "ghu_revoked")
        }
    }
}

struct GitHubCredentialTests {
    @Test func keychainDataRoundTripsAndLogsNoTokens() throws {
        let credential = GitHubCredential(
            tokens: GitHubTokens(
                accessToken: "ghu_secret",
                refreshToken: "ghr_secret",
                expiresAt: start,
                refreshTokenExpiresAt: start.addingTimeInterval(15_897_600)
            ),
            account: reviewer
        )

        let decoded = try GitHubCredential(keychainData: credential.keychainData())

        #expect(decoded == credential)
        var dumped = ""
        dump(credential, to: &dumped)
        for text in ["\(credential)", String(reflecting: credential), dumped] {
            #expect(!text.contains("ghu_secret"))
            #expect(!text.contains("ghr_secret"))
        }
        #expect("\(credential)".contains("octo-reviewer"))
    }

    @Test func displayNameFallsBackToLogin() {
        #expect(GitHubAccount(id: 1, login: "octo", name: nil).displayName == "octo")
        #expect(GitHubAccount(id: 1, login: "octo", name: "").displayName == "octo")
    }
}
