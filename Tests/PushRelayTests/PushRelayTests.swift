import Foundation
import LinearAPI
@testable import PushRelay
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Records requests and answers from a script, in order.
final class ScriptedRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [(Int, String)]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [(Int, String)]) {
        self.responses = responses
    }

    var transport: PushRelayTransport {
        { request in
            let (status, body) = self.next(request)
            let response = HTTPURLResponse(
                url: request.url ?? URL(fileURLWithPath: "/"),
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )
            return (Data(body.utf8), response!)
        }
    }

    private func next(_ request: URLRequest) -> (Int, String) {
        lock.lock()
        defer { lock.unlock() }
        requests.append(request)
        return responses.isEmpty ? (500, "") : responses.removeFirst()
    }
}

private let relayURL = URL(string: "https://relay.example.com/linui")!
private let token = DeviceToken(Data(repeating: 0xAB, count: 32))
private let secret = String(repeating: "s", count: 43)

private func bodyJSON(_ request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

struct PushRelayConfigTests {
    @Test func noValueMeansNoRelay() throws {
        #expect(try PushRelayConfig.resolve(nil) == nil)
        #expect(try PushRelayConfig.resolve("  ") == nil)
    }

    @Test func acceptsHTTPSAndLoopbackHTTP() throws {
        #expect(try PushRelayConfig.resolve("https://relay.example.com")?.baseURL.host == "relay.example.com")
        #expect(try PushRelayConfig.resolve("http://localhost:8790")?.baseURL.port == 8790)
    }

    @Test func rejectsPlainHTTPAndJunk() {
        #expect(throws: PushRelayError.relayMustUseHTTPS("http://relay.example.com")) {
            try PushRelayConfig.resolve("http://relay.example.com")
        }
        #expect(throws: PushRelayError.self) { try PushRelayConfig.resolve("relay") }
        #expect(throws: PushRelayError.self) { try PushRelayConfig.resolve("https://relay.example.com/?x=1") }
    }
}

struct DeviceTokenTests {
    @Test func hexEncodesAPNsData() {
        #expect(DeviceToken(Data([0x00, 0x0F, 0xA0, 0xFF])).hex == "000fa0ff")
        #expect(token.hex == String(repeating: "ab", count: 32))
    }

    @Test func parsesOnlyPlausibleHex() {
        #expect(DeviceToken(hex: String(repeating: "AB", count: 32))?.hex == String(
            repeating: "ab",
            count: 32
        ))
        #expect(DeviceToken(hex: "abc") == nil)
        #expect(DeviceToken(hex: String(repeating: "zz", count: 32)) == nil)
    }
}

struct RelayAuthorizationTests {
    @Test func authorizeRequestAsksForReadOnly() throws {
        let pkce = PKCE(verifier: String(repeating: "v", count: 43), challenge: "challenge")
        let request = RelayAuthorization.authorizeRequest(config: .placeholder, state: "s1", pkce: pkce)
        let url = try #require(request.url())
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "scope" }?.value == "read")
        #expect(items.first { $0.name == "code_challenge" }?.value == "challenge")
        #expect(OAuthClientConfig.placeholder.scopes == ["read", "write"])
    }
}

struct PushRelayClientTests {
    @Test func registerSendsTheCodeAndDevice() async throws {
        let relay = ScriptedRelay([
            (
                201,
                #"{"sessionId":"s-1","secret":"\#(secret)","pollIntervalSeconds":30,"pushContent":"minimal"}"#
            ),
        ])
        let client = PushRelayClient(config: PushRelayConfig(baseURL: relayURL), transport: relay.transport)
        let registration = try await client.register(
            authorization: RelayAuthorization(code: "c", codeVerifier: "v", redirectUri: "linui://oauth"),
            device: (token, .sandbox)
        )
        #expect(registration == RelayRegistration(
            sessionId: "s-1",
            secret: secret,
            pollIntervalSeconds: 30,
            pushContent: "minimal"
        ))

        let request = try #require(relay.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://relay.example.com/linui/v1/sessions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try bodyJSON(request)
        let authorization = try #require(body["authorization"] as? [String: String])
        #expect(authorization == ["code": "c", "codeVerifier": "v", "redirectUri": "linui://oauth"])
        let device = try #require(body["device"] as? [String: String])
        #expect(device == ["token": token.hex, "environment": "sandbox"])
    }

    @Test func deviceRoutesUseTheSecret() async throws {
        let relay = ScriptedRelay([(204, ""), (404, #"{"error":"not_found","message":"x"}"#)])
        let client = PushRelayClient(config: PushRelayConfig(baseURL: relayURL), transport: relay.transport)
        try await client.registerDevice(token, environment: .production, secret: secret)
        let removed = try await client.removeDevice(token, secret: secret)
        #expect(!removed)

        let put = try #require(relay.requests.first)
        #expect(put.httpMethod == "PUT")
        #expect(put.url?.path == "/linui/v1/session/devices/\(token.hex)")
        #expect(put.value(forHTTPHeaderField: "Authorization") == "Bearer \(secret)")
        #expect(try bodyJSON(put)["environment"] as? String == "production")
        #expect(relay.requests.last?.httpMethod == "DELETE")
    }

    @Test func statusDecodesReauth() async throws {
        let relay = ScriptedRelay([
            (200, #"{"sessionId":"s-1","status":"reauth","deviceCount":1,"pollIntervalSeconds":30}"#),
        ])
        let client = PushRelayClient(config: PushRelayConfig(baseURL: relayURL), transport: relay.transport)
        let status = try await client.status(secret: secret)
        #expect(status.status == .reauth)
        #expect(status.deviceCount == 1)
    }

    @Test func signOutReportsRevocationAndToleratesAGoneSession() async throws {
        let relay = ScriptedRelay([
            (200, #"{"deleted":true,"revoked":false}"#),
            (401, #"{"error":"unauthorized","message":"Unknown"}"#),
        ])
        let client = PushRelayClient(config: PushRelayConfig(baseURL: relayURL), transport: relay.transport)
        #expect(try await client.signOut(secret: secret) == .deleted(revoked: false))
        #expect(try await client.signOut(secret: secret) == .alreadyGone)
        #expect(relay.requests
            .allSatisfy { $0.httpMethod == "DELETE" && $0.url?.path == "/linui/v1/session" })
    }

    @Test func relayErrorsSurfaceTheirCode() async throws {
        let relay = ScriptedRelay([
            (
                403,
                #"{"error":"workspace_not_allowed","message":"This relay does not serve your workspace."}"#
            ),
            (401, ""),
            (502, "<html>"),
        ])
        let client = PushRelayClient(config: PushRelayConfig(baseURL: relayURL), transport: relay.transport)
        let authorization = RelayAuthorization(code: "c", codeVerifier: "v", redirectUri: "r")
        await #expect(throws: PushRelayError.rejected(
            status: 403,
            error: "workspace_not_allowed",
            message: "This relay does not serve your workspace."
        )) {
            try await client.register(authorization: authorization)
        }
        await #expect(throws: PushRelayError.unauthorized) { try await client.status(secret: secret) }
        await #expect(throws: PushRelayError.unexpectedResponse(status: 502)) {
            try await client.status(secret: secret)
        }
    }
}
