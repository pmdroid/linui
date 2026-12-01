import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum OAuthTokenError: Error, Equatable, Sendable {
    /// Linear refused the grant (`invalid_grant`, `invalid_client`, …): the
    /// refresh token expired or was revoked. Only a new sign-in helps.
    case rejected(status: Int, code: String?)
    /// 429, 5xx or another status that may pass. Keep the tokens and retry.
    case unavailable(status: Int)
    /// A 2xx body without the expected fields.
    case malformedResponse
}

/// Code exchange, refresh and revoke calls against Linear's OAuth endpoints
/// for a public (PKCE) client: `client_id` only, no client secret.
public struct OAuthTokenClient: Sendable {
    public var clientID: String
    public var tokenURL: URL
    public var revokeURL: URL
    public var transport: any HTTPTransport
    public var now: @Sendable () -> Date

    public init(
        clientID: String,
        transport: any HTTPTransport,
        tokenURL: URL = LinearEndpoint.token,
        revokeURL: URL = LinearEndpoint.revoke,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.clientID = clientID
        self.transport = transport
        self.tokenURL = tokenURL
        self.revokeURL = revokeURL
        self.now = now
    }

    /// `grant_type=authorization_code` with the PKCE verifier: the last step
    /// of sign-in. `redirectURI` must be the one the authorize URL sent, or
    /// Linear answers `invalid_grant`.
    public func exchange(
        code: String,
        codeVerifier: String,
        redirectURI: String
    ) async throws -> OAuthTokens {
        try await requestTokens([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", redirectURI),
            ("client_id", clientID),
            ("code_verifier", codeVerifier),
        ])
    }

    /// `grant_type=refresh_token`. Linear rotates both tokens. Sending the same
    /// refresh token again within 30 minutes returns the same new pair, which
    /// is how a lost response is recovered.
    public func refresh(using refreshToken: String) async throws -> OAuthTokens {
        try await requestTokens([
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID),
        ])
    }

    private func requestTokens(_ fields: [(String, String)]) async throws -> OAuthTokens {
        // Expiry counts from before the request, so a slow response errs early.
        let issuedAt = now()
        let request = Self.formRequest(url: tokenURL, fields: fields)
        let (data, response) = try await transport.send(request)
        try Self.check(response, data: data)
        guard let body = try? JSONDecoder().decode(TokenResponse.self, from: data),
              !body.accessToken.isEmpty,
              !body.refreshToken.isEmpty
        else {
            throw OAuthTokenError.malformedResponse
        }
        return OAuthTokens(
            accessToken: body.accessToken,
            refreshToken: body.refreshToken,
            expiresAt: issuedAt.addingTimeInterval(body.expiresIn)
        )
    }

    /// `POST /oauth/revoke` with `token`. Linear revokes the whole grant, so
    /// the access token stops working too. A 400 means the token was already
    /// revoked or expired, which is the outcome sign-out wants.
    public func revoke(refreshToken: String) async throws {
        let request = Self.formRequest(url: revokeURL, fields: [
            ("token", refreshToken),
            ("token_type_hint", "refresh_token"),
        ])
        let (data, response) = try await transport.send(request)
        if response.statusCode == 400 {
            return
        }
        try Self.check(response, data: data)
    }

    static func formRequest(url: URL, fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(formEncode(fields).utf8)
        return request
    }

    public static func formEncode(_ fields: [(String, String)]) -> String {
        fields
            .map { "\(percentEncode($0.0))=\(percentEncode($0.1))" }
            .joined(separator: "&")
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func percentEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    private static func check(_ response: HTTPURLResponse, data: Data) throws {
        let status = response.statusCode
        if (200 ..< 300).contains(status) {
            return
        }
        if status == 400 || status == 401 {
            let code = try? JSONDecoder().decode(ErrorResponse.self, from: data).error
            throw OAuthTokenError.rejected(status: status, code: code)
        }
        throw OAuthTokenError.unavailable(status: status)
    }
}

private struct TokenResponse: Decodable {
    var accessToken: String
    var refreshToken: String
    var expiresIn: TimeInterval

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

private struct ErrorResponse: Decodable {
    var error: String?
}
