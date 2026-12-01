import Foundation
import LinearAPI

/// Where the optional push relay lives. LinUI runs without one: when no relay is
/// configured, `PushRelayConfig.resolve` returns `nil` and nothing in this module
/// is used. See `relay/README.md`.
public struct PushRelayConfig: Equatable, Sendable, Codable {
    public var baseURL: URL

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    /// Turns a user setting or build value into a config. Returns `nil` for an
    /// empty value, which means "no relay".
    public static func resolve(_ value: String?) throws -> PushRelayConfig? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return nil
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              components.query == nil, components.fragment == nil
        else {
            throw PushRelayError.invalidRelayURL(trimmed)
        }
        let isLoopback = host == "localhost" || host == "127.0.0.1" || host == "::1"
        guard scheme == "https" || (scheme == "http" && isLoopback) else {
            throw PushRelayError.relayMustUseHTTPS(trimmed)
        }
        guard let url = components.url else {
            throw PushRelayError.invalidRelayURL(trimmed)
        }
        return PushRelayConfig(baseURL: url)
    }
}

public enum APNsEnvironment: String, Equatable, Sendable, Codable {
    case production
    case sandbox
}

/// An APNs device token as the relay expects it: lowercase hex.
public struct DeviceToken: Equatable, Sendable, Hashable {
    public let hex: String

    public init(_ data: Data) {
        hex = data.map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    public init?(hex: String) {
        let lower = hex.lowercased()
        guard (64 ... 200).contains(lower.count),
              lower.allSatisfy({ $0.isHexDigit && $0.isASCII })
        else {
            return nil
        }
        self.hex = lower
    }
}

/// A Linear authorization code the app obtained for the relay and did not exchange.
public struct RelayAuthorization: Equatable, Sendable, Codable {
    public var code: String
    public var codeVerifier: String
    public var redirectUri: String

    public init(code: String, codeVerifier: String, redirectUri: String) {
        self.code = code
        self.codeVerifier = codeVerifier
        self.redirectUri = redirectUri
    }

    /// The authorize URL for the relay's own grant: same OAuth app as sign-in,
    /// but `read` scope only, because the relay never writes. The relay needs a
    /// separate grant since Linear rotates refresh tokens.
    public static func authorizeRequest(
        config: OAuthClientConfig,
        state: String,
        pkce: PKCE
    ) -> OAuthAuthorizeRequest {
        var readOnly = config
        readOnly.scopes = ["read"]
        return OAuthAuthorizeRequest(config: readOnly, state: state, codeChallenge: pkce.challenge)
    }
}

/// Returned once by `POST /v1/sessions`. Keep `secret` in the Keychain with a
/// `ThisDeviceOnly` accessibility class; the relay cannot show it again.
public struct RelayRegistration: Equatable, Sendable, Codable {
    public var sessionId: String
    public var secret: String
    public var pollIntervalSeconds: Double
    public var pushContent: String

    public init(sessionId: String, secret: String, pollIntervalSeconds: Double, pushContent: String) {
        self.sessionId = sessionId
        self.secret = secret
        self.pollIntervalSeconds = pollIntervalSeconds
        self.pushContent = pushContent
    }
}

public struct RelaySessionStatus: Equatable, Sendable, Codable {
    public enum State: String, Equatable, Sendable, Codable {
        /// The relay polls and pushes.
        case active
        /// Linear revoked the relay's grant. Offer to turn push on again.
        case reauth
    }

    public var sessionId: String
    public var status: State
    public var deviceCount: Int
    public var pollIntervalSeconds: Double

    public init(sessionId: String, status: State, deviceCount: Int, pollIntervalSeconds: Double) {
        self.sessionId = sessionId
        self.status = status
        self.deviceCount = deviceCount
        self.pollIntervalSeconds = pollIntervalSeconds
    }
}

public enum RelaySignOutResult: Equatable, Sendable {
    /// The relay deleted the session. `revoked` is false when Linear could not
    /// confirm the revocation; tell the user to revoke LinUI in Linear's settings.
    case deleted(revoked: Bool)
    /// The relay no longer knew the session (already signed out or swept).
    case alreadyGone
}

public enum PushRelayError: Error, Equatable, Sendable {
    case invalidRelayURL(String)
    case relayMustUseHTTPS(String)
    /// The session secret is unknown to the relay. Forget it.
    case unauthorized
    /// The relay refused the request (`error` is the relay's error code).
    case rejected(status: Int, error: String, message: String)
    case unexpectedResponse(status: Int)
}
