import Foundation
import LinearAPI
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum GitHubAuthError: Error, Equatable, Sendable {
    /// The user pressed Cancel on github.com (`access_denied`).
    case accessDenied
    /// The user didn't enter the code in time (`expired_token`).
    case codeExpired
    /// Device flow is off in the GitHub App's settings.
    case deviceFlowDisabled
    /// GitHub doesn't know the client ID, usually the checked-in placeholder.
    case incorrectClientCredentials
    /// The refresh token expired, was already used, or was revoked
    /// (`bad_refresh_token`). Only a new sign-in helps.
    case refreshRejected
    /// The API refused the access token (401).
    case unauthorized
    /// Another OAuth `error` code.
    case oauth(code: String)
    /// 429, 5xx or another status that may pass.
    case unavailable(status: Int)
    /// A 2xx body without the expected fields.
    case malformedResponse
}

/// What the user needs to finish a device-flow sign-in: open
/// `verificationURI` and enter `userCode`.
public struct GitHubDeviceAuthorization: Equatable, Sendable {
    public var userCode: String
    public var verificationURI: URL
    public var expiresAt: Date
    /// Minimum seconds between token polls.
    public var interval: Int
    var deviceCode: String

    public init(userCode: String, verificationURI: URL, expiresAt: Date, interval: Int, deviceCode: String) {
        self.userCode = userCode
        self.verificationURI = verificationURI
        self.expiresAt = expiresAt
        self.interval = interval
        self.deviceCode = deviceCode
    }
}

extension GitHubDeviceAuthorization: CustomStringConvertible {
    public var description: String {
        "GitHubDeviceAuthorization(userCode: \(userCode), expiresAt: \(expiresAt), deviceCode: <redacted>)"
    }
}

/// Device flow, refresh and `/user` for a GitHub App used as a public client.
///
/// Only the client ID is sent. GitHub doesn't require the client secret for
/// device-flow tokens, including when they are refreshed, so no secret ships
/// in the app. GitHub reports OAuth errors in a 200 body, so every response
/// is checked for an `error` field.
public struct GitHubAuthClient: Sendable {
    public var clientID: String
    public var transport: any HTTPTransport
    public var deviceCodeURL: URL
    public var tokenURL: URL
    public var userURL: URL
    public var now: @Sendable () -> Date
    public var sleep: @Sendable (Duration) async throws -> Void

    public init(
        clientID: String,
        transport: any HTTPTransport,
        deviceCodeURL: URL = GitHubAuthEndpoint.deviceCode,
        tokenURL: URL = GitHubAuthEndpoint.accessToken,
        userURL: URL = GitHubAuthEndpoint.user,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.clientID = clientID
        self.transport = transport
        self.deviceCodeURL = deviceCodeURL
        self.tokenURL = tokenURL
        self.userURL = userURL
        self.now = now
        self.sleep = sleep
    }

    /// Step 1: ask GitHub for a user code.
    public func requestDeviceCode() async throws -> GitHubDeviceAuthorization {
        let requestedAt = now()
        let body = try await post(deviceCodeURL, fields: [("client_id", clientID)])
        guard let deviceCode = body.deviceCode, !deviceCode.isEmpty,
              let userCode = body.userCode, !userCode.isEmpty,
              let uri = body.verificationURI.flatMap(URL.init(string:))
        else {
            throw GitHubAuthError.malformedResponse
        }
        return GitHubDeviceAuthorization(
            userCode: userCode,
            verificationURI: uri,
            expiresAt: requestedAt.addingTimeInterval(TimeInterval(body.expiresIn ?? 900)),
            interval: max(body.interval ?? 5, 1),
            deviceCode: deviceCode
        )
    }

    /// Step 2: poll until the user approves, declines, or the code expires.
    ///
    /// Waits `interval` seconds before each poll and adds 5 seconds on
    /// `slow_down`, as GitHub asks. A dropped connection or 5xx is retried on
    /// the next tick until the code expires. Cancelling the task stops it.
    public func pollForTokens(_ authorization: GitHubDeviceAuthorization) async throws -> GitHubTokens {
        var interval = authorization.interval
        while true {
            try await sleep(.seconds(interval))
            try Task.checkCancellation()
            guard now() < authorization.expiresAt else {
                throw GitHubAuthError.codeExpired
            }
            let issuedAt = now()
            let body: WireTokenResponse
            do {
                body = try await post(tokenURL, fields: [
                    ("client_id", clientID),
                    ("device_code", authorization.deviceCode),
                    ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
                ])
            } catch GitHubAuthError.oauth(code: "authorization_pending") {
                continue
            } catch GitHubAuthError.oauth(code: "slow_down") {
                interval += 5
                continue
            } catch GitHubAuthError.unavailable {
                continue
            } catch let error as GitHubAuthError {
                throw error
            } catch {
                if error is CancellationError || Task.isCancelled {
                    throw CancellationError()
                }
                continue
            }
            return try body.tokens(issuedAt: issuedAt)
        }
    }

    /// `grant_type=refresh_token`. GitHub rotates both tokens; the old
    /// refresh token stops working once this succeeds.
    public func refresh(using refreshToken: String) async throws -> GitHubTokens {
        let issuedAt = now()
        let body: WireTokenResponse
        do {
            body = try await post(tokenURL, fields: [
                ("client_id", clientID),
                ("grant_type", "refresh_token"),
                ("refresh_token", refreshToken),
            ])
        } catch GitHubAuthError.oauth(code: "bad_refresh_token") {
            throw GitHubAuthError.refreshRejected
        }
        return try body.tokens(issuedAt: issuedAt)
    }

    /// `GET /user` for the account shown in Settings.
    public func fetchAccount(accessToken: String) async throws -> GitHubAccount {
        var request = URLRequest(url: userURL)
        request.httpMethod = "GET"
        GitHubAuthorizedTransport.prepare(&request, token: accessToken)
        let (data, response) = try await transport.send(request)
        switch response.statusCode {
        case 200 ..< 300:
            break
        case 401:
            throw GitHubAuthError.unauthorized
        default:
            throw GitHubAuthError.unavailable(status: response.statusCode)
        }
        guard let user = try? JSONDecoder().decode(WireUser.self, from: data), !user.login.isEmpty else {
            throw GitHubAuthError.malformedResponse
        }
        return GitHubAccount(
            id: user.id,
            login: user.login,
            name: user.name,
            avatarURL: user.avatarURL.flatMap(URL.init(string:))
        )
    }

    // MARK: - Wire

    private func post(_ url: URL, fields: [(String, String)]) async throws -> WireTokenResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // Without this GitHub answers form-encoded.
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(OAuthTokenClient.formEncode(fields).utf8)
        let (data, response) = try await transport.send(request)
        let body = try? JSONDecoder().decode(WireTokenResponse.self, from: data)
        if let code = body?.error {
            throw Self.error(for: code)
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw GitHubAuthError.unavailable(status: response.statusCode)
        }
        guard let body else {
            throw GitHubAuthError.malformedResponse
        }
        return body
    }

    private static func error(for code: String) -> GitHubAuthError {
        switch code {
        case "access_denied":
            .accessDenied
        case "expired_token":
            .codeExpired
        case "device_flow_disabled":
            .deviceFlowDisabled
        case "incorrect_client_credentials":
            .incorrectClientCredentials
        default:
            .oauth(code: code)
        }
    }
}

/// Device code, token and error responses share one shape; GitHub fills in
/// the fields that apply.
private struct WireTokenResponse: Decodable {
    var error: String?
    var deviceCode: String?
    var userCode: String?
    var verificationURI: String?
    var expiresIn: Int?
    var interval: Int?
    var accessToken: String?
    var refreshToken: String?
    var refreshTokenExpiresIn: Int?

    enum CodingKeys: String, CodingKey {
        case error
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURI = "verification_uri"
        case expiresIn = "expires_in"
        case interval
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case refreshTokenExpiresIn = "refresh_token_expires_in"
    }

    /// Expiry counts from before the request, so a slow response errs early.
    func tokens(issuedAt: Date) throws -> GitHubTokens {
        guard let accessToken, !accessToken.isEmpty else {
            throw GitHubAuthError.malformedResponse
        }
        let refresh = refreshToken.flatMap { $0.isEmpty ? nil : $0 }
        return GitHubTokens(
            accessToken: accessToken,
            refreshToken: refresh,
            expiresAt: expiresIn.map { issuedAt.addingTimeInterval(TimeInterval($0)) },
            refreshTokenExpiresAt: refresh == nil
                ? nil
                : refreshTokenExpiresIn.map { issuedAt.addingTimeInterval(TimeInterval($0)) }
        )
    }
}

private struct WireUser: Decodable {
    var id: Int
    var login: String
    var name: String?
    var avatarURL: String?

    enum CodingKeys: String, CodingKey {
        case id
        case login
        case name
        case avatarURL = "avatar_url"
    }
}
