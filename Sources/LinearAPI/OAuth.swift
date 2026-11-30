import Crypto
import Foundation

public enum LinearEndpoint {
    public static let graphql = staticURL("https://api.linear.app/graphql")
    public static let authorize = staticURL("https://linear.app/oauth/authorize")
    public static let token = staticURL("https://api.linear.app/oauth/token")
    public static let revoke = staticURL("https://api.linear.app/oauth/revoke")
}

public struct OAuthClientConfig: Equatable, Sendable, Codable {
    public var linearClientID: String
    public var linearRedirectURI: String
    public var scopes: [String]
    public var githubClientID: String

    public init(
        linearClientID: String,
        linearRedirectURI: String,
        scopes: [String],
        githubClientID: String
    ) {
        self.linearClientID = linearClientID
        self.linearRedirectURI = linearRedirectURI
        self.scopes = scopes
        self.githubClientID = githubClientID
    }

    /// Checked-in stand-in. Replace it locally; do not commit a real client ID.
    public static let placeholder = OAuthClientConfig(
        linearClientID: "YOUR_LINEAR_CLIENT_ID",
        linearRedirectURI: "http://localhost:8787/oauth/callback",
        scopes: ["read", "write"],
        githubClientID: "YOUR_GITHUB_CLIENT_ID"
    )

    public var isPlaceholder: Bool {
        linearClientID.hasPrefix("YOUR_") && githubClientID.hasPrefix("YOUR_")
    }

    public static func load(from data: Data) throws -> OAuthClientConfig {
        let config = try JSONDecoder().decode(OAuthClientConfig.self, from: data)
        try config.validate()
        return config
    }

    public func validate() throws {
        if linearClientID.isEmpty || githubClientID.isEmpty {
            throw OAuthConfigError.emptyClientID
        }
        if !scopes.contains("read") || !scopes.contains("write") {
            throw OAuthConfigError.missingReadWriteScope
        }
        try Self.validateRedirect(linearRedirectURI)
    }

    private static func validateRedirect(_ value: String) throws {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty
        else {
            throw OAuthConfigError.redirectMustBeHTTPOrHTTPS(value)
        }
    }
}

public enum OAuthConfigError: Error, Equatable, Sendable {
    case emptyClientID
    case redirectMustBeHTTPOrHTTPS(String)
    case missingReadWriteScope
}

public struct PKCE: Equatable, Sendable {
    public var verifier: String
    public var challenge: String

    public init(verifier: String, challenge: String) {
        self.verifier = verifier
        self.challenge = challenge
    }

    public static func generate() -> PKCE {
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 32)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: .min ... .max, using: &generator)
        }
        let verifier = base64URL(Data(bytes))
        return PKCE(verifier: verifier, challenge: challenge(for: verifier))
    }

    public static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URL(Data(digest))
    }
}

public struct OAuthAuthorizeRequest: Equatable, Sendable {
    public var config: OAuthClientConfig
    public var state: String
    public var codeChallenge: String

    public init(config: OAuthClientConfig, state: String, codeChallenge: String) {
        self.config = config
        self.state = state
        self.codeChallenge = codeChallenge
    }

    public func url(base: URL = LinearEndpoint.authorize) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: config.linearClientID),
            URLQueryItem(name: "redirect_uri", value: config.linearRedirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: config.scopes.joined(separator: ",")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "actor", value: "user"),
        ]
        return components.url
    }
}

private func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}
