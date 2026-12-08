import Crypto
import Foundation

public enum LinearEndpoint {
    public static let graphql = staticURL("https://api.linear.app/graphql")
    public static let authorize = staticURL("https://linear.app/oauth/authorize")
    public static let token = staticURL("https://api.linear.app/oauth/token")
    public static let revoke = staticURL("https://api.linear.app/oauth/revoke")
}

/// The LinUI OAuth application registered in Linear (grant type
/// `authorization_code`, PKCE). A client ID is public. Linear accepts a PKCE
/// token exchange without the client secret, so the secret stays in Linear's
/// settings and never enters the repo or the app.
public enum LinearOAuthApp {
    public static let clientID = "dee6ce5b011df551f3e6fec5a669654c"
}

public struct OAuthClientConfig: Equatable, Sendable, Codable {
    public static func fromBundle(_ bundle: Bundle = .main) -> Self {
        guard let url = bundle.url(forResource: "oauth", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? load(from: data)
        else {
            return .bundled
        }
        return config
    }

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

    /// What the app signs in with when no `Config/oauth.json` is bundled.
    ///
    /// The loopback redirect for now: the https callback host is still the
    /// `linui.example.com` placeholder and `Site/` is not deployed yet. Switch
    /// this to `.production` once the host serves `Site/` (README, "Changing
    /// the callback domain").
    public static let bundled = development

    /// Signed release builds: the LinUI Linear app and the https callback page.
    public static let production = OAuthClientConfig(
        linearClientID: LinearOAuthApp.clientID,
        linearRedirectURI: LinearRedirect.production.absoluteString,
        scopes: ["read", "write"],
        githubClientID: "YOUR_GITHUB_CLIENT_ID"
    )

    /// Local builds: the same Linear app, returning to a loopback listener.
    public static let development = OAuthClientConfig(
        linearClientID: LinearOAuthApp.clientID,
        linearRedirectURI: LinearRedirect.development.absoluteString,
        scopes: ["read", "write"],
        githubClientID: "YOUR_GITHUB_CLIENT_ID"
    )

    /// Template for `Config/oauth.json`, which points a local build at your
    /// own OAuth apps. Keep that copy out of git.
    public static let placeholder = OAuthClientConfig(
        linearClientID: "YOUR_LINEAR_CLIENT_ID",
        linearRedirectURI: LinearRedirect.development.absoluteString,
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

    /// A 43-character verifier from 32 random bytes (RFC 7636 section 4.1)
    /// and its S256 challenge.
    public static func generate() -> PKCE {
        let verifier = randomBase64URL(byteCount: 32)
        return PKCE(verifier: verifier, challenge: challenge(for: verifier))
    }

    public static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URL(Data(digest))
    }
}

/// The `state` parameter: 32 random bytes, base64url. The callback must
/// return it unchanged, which ties the reply to the request this app sent.
public enum OAuthState {
    public static func generate() -> String {
        randomBase64URL(byteCount: 32)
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

/// Bytes from the system's cryptographically secure generator.
private func randomBase64URL(byteCount: Int) -> String {
    var generator = SystemRandomNumberGenerator()
    let bytes = (0 ..< byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    return base64URL(Data(bytes))
}

private func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}
