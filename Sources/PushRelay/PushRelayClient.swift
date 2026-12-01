import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Sends one request and returns the body and HTTP response. Injected so tests
/// and previews never touch the network.
public typealias PushRelayTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// Client for the optional LinUI push relay (`relay/` in this repository).
///
/// Nothing else in LinUI depends on it. The app creates a client only when the
/// user configured a relay; without one, inbox polling in the app is unchanged.
public struct PushRelayClient: Sendable {
    public let config: PushRelayConfig
    private let transport: PushRelayTransport

    public init(
        config: PushRelayConfig,
        transport: @escaping PushRelayTransport = PushRelayClient.urlSession
    ) {
        self.config = config
        self.transport = transport
    }

    /// Hands the relay an unexchanged authorization code and, optionally, the
    /// first device. Store the returned secret in the Keychain.
    public func register(
        authorization: RelayAuthorization,
        device: (token: DeviceToken, environment: APNsEnvironment)? = nil
    ) async throws -> RelayRegistration {
        var body: [String: AnyEncodable] = ["authorization": AnyEncodable(authorization)]
        if let device {
            body["device"] = AnyEncodable(DeviceBody(
                token: device.token.hex,
                environment: device.environment
            ))
        }
        let request = try makeRequest("POST", path: "v1/sessions", secret: nil, body: body)
        let (data, _) = try await send(request, expecting: [201])
        return try decode(RelayRegistration.self, from: data)
    }

    public func status(secret: String) async throws -> RelaySessionStatus {
        let request = try makeRequest("GET", path: "v1/session", secret: secret)
        let (data, _) = try await send(request, expecting: [200])
        return try decode(RelaySessionStatus.self, from: data)
    }

    /// Adds a device, or updates it after APNs issued a new token.
    public func registerDevice(
        _ token: DeviceToken,
        environment: APNsEnvironment,
        secret: String
    ) async throws {
        let request = try makeRequest(
            "PUT",
            path: "v1/session/devices/\(token.hex)",
            secret: secret,
            body: ["environment": AnyEncodable(environment)]
        )
        _ = try await send(request, expecting: [204])
    }

    /// Removes one device. Returns false when the relay did not know it.
    @discardableResult
    public func removeDevice(_ token: DeviceToken, secret: String) async throws -> Bool {
        let request = try makeRequest("DELETE", path: "v1/session/devices/\(token.hex)", secret: secret)
        let (_, response) = try await send(request, expecting: [204, 404])
        return response.statusCode == 204
    }

    /// Sign-out: the relay stops polling, deletes everything it holds for this
    /// session, and revokes its Linear grant. Call before the app's own sign-out.
    public func signOut(secret: String) async throws -> RelaySignOutResult {
        let request = try makeRequest("DELETE", path: "v1/session", secret: secret)
        do {
            let (data, _) = try await send(request, expecting: [200])
            let body = try decode(SignOutBody.self, from: data)
            return .deleted(revoked: body.revoked)
        } catch PushRelayError.unauthorized {
            return .alreadyGone
        }
    }

    // MARK: - Requests

    func makeRequest(
        _ method: String,
        path: String,
        secret: String?,
        body: [String: AnyEncodable]? = nil
    ) throws -> URLRequest {
        var request = URLRequest(url: config.baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let secret {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            request.httpBody = try encoder.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func send(
        _ request: URLRequest,
        expecting codes: Set<Int>
    ) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await transport(request)
        if codes.contains(response.statusCode) {
            return (data, response)
        }
        if response.statusCode == 401 {
            throw PushRelayError.unauthorized
        }
        if let body = try? JSONDecoder().decode(ErrorBody.self, from: data) {
            throw PushRelayError.rejected(
                status: response.statusCode,
                error: body.error,
                message: body.message
            )
        }
        throw PushRelayError.unexpectedResponse(status: response.statusCode)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw PushRelayError.unexpectedResponse(status: 200)
        }
    }

    public static let urlSession: PushRelayTransport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PushRelayError.unexpectedResponse(status: 0)
        }
        return (data, http)
    }
}

private struct DeviceBody: Encodable {
    var token: String
    var environment: APNsEnvironment
}

private struct SignOutBody: Decodable {
    var deleted: Bool
    var revoked: Bool
}

private struct ErrorBody: Decodable {
    var error: String
    var message: String
}

struct AnyEncodable: Encodable, @unchecked Sendable {
    private let encodeValue: (Encoder) throws -> Void

    init(_ value: some Encodable) {
        encodeValue = value.encode(to:)
    }

    func encode(to encoder: Encoder) throws {
        try encodeValue(encoder)
    }
}
