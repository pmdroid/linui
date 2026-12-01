import Foundation

/// Linear OAuth credentials. Access tokens last 24 hours; refresh tokens last
/// 30 days and rotate on every refresh, so all three values are always stored
/// together.
///
/// `description`, `debugDescription` and the reflection mirror leave the
/// tokens out, so printing, `dump` or string interpolation can't leak them
/// into logs.
public struct OAuthTokens: Equatable, Sendable, Codable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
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
        self = try decoder.decode(OAuthTokens.self, from: keychainData)
    }
}

extension OAuthTokens: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "OAuthTokens(expiresAt: \(expiresAt), tokens: <redacted>)"
    }

    public var debugDescription: String {
        description
    }

    public var customMirror: Mirror {
        Mirror(self, children: ["expiresAt": expiresAt], displayStyle: .struct)
    }
}

/// Where the token store keeps its one item. The app uses
/// `KeychainTokenPersistence`; tests use an in-memory fake.
public protocol TokenPersistence: Sendable {
    func load() throws -> OAuthTokens?
    /// Replaces the stored tokens in one write.
    func save(_ tokens: OAuthTokens) throws
    /// Removes the item. Succeeds when there is nothing to remove.
    func delete() throws
}
