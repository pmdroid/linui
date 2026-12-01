import Foundation
import LinUICore

/// One entry of a GraphQL `errors` array, with the extension fields Linear sends.
public struct LinearGraphQLErrorDetail: Equatable, Sendable {
    public var message: String
    /// `extensions.code`, for example `AUTHENTICATION_ERROR` or `RATELIMITED`.
    public var code: String?
    /// `extensions.type`, for example `authentication error`.
    public var type: String?
    /// `extensions.userPresentableMessage`: safe to show in the UI.
    public var userPresentableMessage: String?

    public init(
        message: String,
        code: String? = nil,
        type: String? = nil,
        userPresentableMessage: String? = nil
    ) {
        self.message = message
        self.code = code
        self.type = type
        self.userPresentableMessage = userPresentableMessage
    }

    /// The message to show a person: Linear's user-facing text when present, else the raw message.
    public var displayMessage: String {
        if let userPresentableMessage, !userPresentableMessage.isEmpty {
            return userPresentableMessage
        }
        return message
    }

    /// Reads the `errors` array of a GraphQL response body. Returns an empty array for anything else.
    public static func parse(responseBody body: Data) -> [LinearGraphQLErrorDetail] {
        guard let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: body) else {
            return []
        }
        return envelope.errors?.map { error in
            LinearGraphQLErrorDetail(
                message: error.message ?? "",
                code: error.extensions?.code,
                type: error.extensions?.type,
                userPresentableMessage: error.extensions?.userPresentableMessage
            )
        } ?? []
    }
}

private struct ErrorEnvelope: Decodable {
    var errors: [WireError]?
}

private struct WireError: Decodable {
    var message: String?
    var extensions: WireExtensions?
}

private struct WireExtensions: Decodable {
    var code: String?
    var type: String?
    var userPresentableMessage: String?
}

/// Failures from the Linear GraphQL client, typed so the UI can react to each one.
///
/// Signed-out requests fail earlier, with `TokenStoreError.signedOut` from `AuthorizedTransport`.
public enum LinearClientError: Error, Equatable, Sendable {
    /// HTTP 401 or an `AUTHENTICATION_ERROR`: the token was rejected, even after a refresh.
    case unauthorized(message: String)
    /// HTTP 429 or a `RATELIMITED` error. `RateLimitedError` carries `Retry-After` and the
    /// rate-limit headers, the same value `PollScheduler` backs off on.
    case rateLimited(RateLimitedError, message: String)
    /// Any other non-2xx HTTP status.
    case http(statusCode: Int, message: String?)
    /// The response had no data, only GraphQL errors.
    case graphQL([LinearGraphQLErrorDetail])

    public static let authenticationErrorCode = "AUTHENTICATION_ERROR"
    public static let rateLimitedErrorCode = "RATELIMITED"

    /// Maps a complete HTTP response to an error. Returns nil for 2xx responses without an
    /// authentication or rate-limit error; their other GraphQL errors may come with partial data.
    public static func forHTTPResponse(
        statusCode: Int,
        body: Data,
        headers: [String: String],
        now: Date = Date()
    ) -> LinearClientError? {
        let isSuccess = (200 ..< 300).contains(statusCode)
        if isSuccess, body.range(of: Data(#""errors""#.utf8)) == nil {
            return nil
        }
        let errors = LinearGraphQLErrorDetail.parse(responseBody: body)
        let rateLimit = RateLimitedError(
            retryAfter: RateLimitHeaders.retryAfter(from: headers, now: now),
            snapshot: RateLimitHeaders.snapshot(from: headers)
        )
        if statusCode == 401 {
            return .unauthorized(message: authenticationMessage(errors))
        }
        if statusCode == 429 {
            return .rateLimited(rateLimit, message: rateLimitMessage(errors))
        }
        if let error = LinearClientError(graphQLErrors: errors, rateLimit: rateLimit) {
            return error
        }
        if isSuccess {
            return nil
        }
        return .http(statusCode: statusCode, message: errors.first?.displayMessage)
    }

    /// Maps GraphQL error codes that mean the whole request failed. Returns nil for other errors.
    public init?(graphQLErrors errors: [LinearGraphQLErrorDetail], rateLimit: RateLimitedError) {
        let codes = Set(errors.compactMap(\.code))
        if codes.contains(Self.authenticationErrorCode) {
            self = .unauthorized(message: Self.authenticationMessage(errors))
        } else if codes.contains(Self.rateLimitedErrorCode) {
            self = .rateLimited(rateLimit, message: Self.rateLimitMessage(errors))
        } else {
            return nil
        }
    }

    private static func authenticationMessage(_ errors: [LinearGraphQLErrorDetail]) -> String {
        let error = errors.first { $0.code == authenticationErrorCode } ?? errors.first
        return error?.displayMessage ?? "Linear rejected the access token."
    }

    private static func rateLimitMessage(_ errors: [LinearGraphQLErrorDetail]) -> String {
        let error = errors.first { $0.code == rateLimitedErrorCode } ?? errors.first
        return error?.displayMessage ?? "Linear's rate limit was reached."
    }
}
