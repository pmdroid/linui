import Foundation

/// GitHub sign-in endpoints for a GitHub App's device flow. See
/// docs/github-auth.md for why LinUI signs in this way.
public enum GitHubAuthEndpoint {
    public static let deviceCode = githubAuthURL("https://github.com/login/device/code")
    public static let accessToken = githubAuthURL("https://github.com/login/oauth/access_token")
    public static let user = githubAuthURL("https://api.github.com/user")
    /// Where a user revokes LinUI's access. A public client has no secret,
    /// so it can't call GitHub's token-revoke API itself.
    public static let authorizedApps = githubAuthURL("https://github.com/settings/apps/authorizations")
    /// REST API version sent with every request.
    public static let apiVersion = "2022-11-28"
}

/// A user access token from a GitHub App (`ghu_…`).
///
/// With token expiration turned on for the app, GitHub returns an access
/// token that lasts 8 hours and a single-use refresh token (`ghr_…`) that
/// lasts 6 months. With expiration off, only `accessToken` is set and it lasts
/// until revoked.
///
/// `description`, `debugDescription` and the reflection mirror leave the
/// tokens out, so logs can't leak them.
public struct GitHubTokens: Equatable, Sendable, Codable {
    public var accessToken: String
    public var refreshToken: String?
    /// nil when the access token doesn't expire.
    public var expiresAt: Date?
    public var refreshTokenExpiresAt: Date?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        refreshTokenExpiresAt: Date? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.refreshTokenExpiresAt = refreshTokenExpiresAt
    }
}

extension GitHubTokens: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "GitHubTokens(expiresAt: \(expiresAt.map { "\($0)" } ?? "never"), tokens: <redacted>)"
    }

    public var debugDescription: String {
        description
    }

    public var customMirror: Mirror {
        Mirror(self, children: ["expiresAt": expiresAt as Any], displayStyle: .struct)
    }
}

/// The signed-in GitHub user, from `GET /user`.
public struct GitHubAccount: Equatable, Sendable, Codable, Hashable {
    public var id: Int
    public var login: String
    public var name: String?
    public var avatarURL: URL?

    public init(id: Int, login: String, name: String? = nil, avatarURL: URL? = nil) {
        self.id = id
        self.login = login
        self.name = name
        self.avatarURL = avatarURL
    }

    /// The name to show, falling back to the login.
    public var displayName: String {
        if let name, !name.isEmpty {
            return name
        }
        return login
    }
}

/// Tokens plus the account they belong to: the one item kept in the
/// Keychain, so Settings can show who is connected without a network call.
public struct GitHubCredential: Equatable, Sendable, Codable {
    public var tokens: GitHubTokens
    public var account: GitHubAccount

    public init(tokens: GitHubTokens, account: GitHubAccount) {
        self.tokens = tokens
        self.account = account
    }

    /// The bytes kept in the Keychain item.
    public func keychainData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(self)
    }

    public init(keychainData: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        self = try decoder.decode(GitHubCredential.self, from: keychainData)
    }
}

extension GitHubCredential: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "GitHubCredential(account: \(account.login), \(tokens))"
    }

    public var debugDescription: String {
        description
    }

    public var customMirror: Mirror {
        Mirror(self, children: ["account": account, "tokens": tokens], displayStyle: .struct)
    }
}

/// Where the GitHub token store keeps its one item. The app uses
/// `KeychainGitHubCredentialPersistence`; tests use an in-memory fake.
public protocol GitHubCredentialPersistence: Sendable {
    func load() throws -> GitHubCredential?
    /// Replaces the stored credential in one write.
    func save(_ credential: GitHubCredential) throws
    /// Removes the item. Succeeds when there is nothing to remove.
    func delete() throws
}

private func githubAuthURL(_ string: String) -> URL {
    guard let url = URL(string: string) else {
        preconditionFailure("Invalid static URL \(string)")
    }
    return url
}
