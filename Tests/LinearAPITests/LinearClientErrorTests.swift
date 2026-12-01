import Foundation
import LinearAPI
import LinUICore
import Testing

struct LinearClientErrorTests {
    /// Body api.linear.app returned for `Authorization: Bearer <invalid>` on 2026-12-01.
    static let unauthorizedBody = Data(#"""
    {"errors":[{"message":"Authentication required, not authenticated","extensions":{"type":"authentication error",\#
    "code":"AUTHENTICATION_ERROR","statusCode":401,"userError":true,\#
    "userPresentableMessage":"You need to authenticate to access this operation.","meta":{},"http":{"status":401}}}]}
    """#.utf8)

    static let rateLimitedBody = Data(#"""
    {"errors":[{"message":"Rate limit exceeded","extensions":{"code":"RATELIMITED",\#
    "userPresentableMessage":"Too many requests. Try again shortly."}}]}
    """#.utf8)

    static let rateLimitHeaders = [
        "X-RateLimit-Requests-Limit": "1500",
        "X-RateLimit-Requests-Remaining": "0",
        "X-RateLimit-Requests-Reset": "1796065200000",
        "x-ratelimit-complexity-limit": "250000",
        "x-ratelimit-complexity-remaining": "1200",
        "x-ratelimit-complexity-reset": "1796061600000",
        "X-Complexity": "180",
        "Retry-After": "42",
    ]

    static let noLimit = RateLimitedError(retryAfter: nil, snapshot: nil)

    @Test func status401BecomesUnauthorizedWithLinearsMessage() {
        let error = LinearClientError.forHTTPResponse(
            statusCode: 401,
            body: Self.unauthorizedBody,
            headers: [:]
        )
        #expect(error == .unauthorized(message: "You need to authenticate to access this operation."))
    }

    @Test func status401WithoutABodyIsStillUnauthorized() {
        let error = LinearClientError.forHTTPResponse(statusCode: 401, body: Data(), headers: [:])
        #expect(error == .unauthorized(message: "Linear rejected the access token."))
    }

    @Test func status429BecomesRateLimitedWithHeaders() throws {
        let error = LinearClientError.forHTTPResponse(
            statusCode: 429,
            body: Self.rateLimitedBody,
            headers: Self.rateLimitHeaders
        )
        guard case let .rateLimited(rateLimit, message) = error else {
            Issue.record("Expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(message == "Too many requests. Try again shortly.")
        #expect(rateLimit.retryAfter == 42)
        let snapshot = try #require(rateLimit.snapshot)
        #expect(snapshot.requestsRemaining == 0)
        #expect(snapshot.complexityRemaining == 1200)
        #expect(snapshot.queryComplexity == 180)
        #expect(snapshot.exhaustedUntil == Date(timeIntervalSince1970: 1_796_065_200))
    }

    @Test func ratelimitedCodeWinsOverAnotherStatus() {
        let error = LinearClientError.forHTTPResponse(
            statusCode: 400,
            body: Self.rateLimitedBody,
            headers: [:]
        )
        #expect(error == .rateLimited(Self.noLimit, message: "Too many requests. Try again shortly."))
    }

    @Test func graphQLCodesOnA200AreStillTyped() {
        #expect(
            LinearClientError.forHTTPResponse(statusCode: 200, body: Self.unauthorizedBody, headers: [:])
                == .unauthorized(message: "You need to authenticate to access this operation.")
        )
        #expect(
            LinearClientError.forHTTPResponse(statusCode: 200, body: Self.rateLimitedBody, headers: [:])
                == .rateLimited(Self.noLimit, message: "Too many requests. Try again shortly.")
        )
    }

    @Test func successAndPartialErrorsPassThrough() {
        let data = Data(#"{"data":{"notifications":{"nodes":[]}}}"#.utf8)
        #expect(LinearClientError.forHTTPResponse(statusCode: 200, body: data, headers: [:]) == nil)

        let partial = Data(#"{"data":{"issue":null},"errors":[{"message":"Entity not found"}]}"#.utf8)
        #expect(LinearClientError.forHTTPResponse(statusCode: 200, body: partial, headers: [:]) == nil)
    }

    @Test func otherStatusesKeepTheirCode() {
        let body = Data(#"{"errors":[{"message":"Internal error"}]}"#.utf8)
        #expect(
            LinearClientError.forHTTPResponse(statusCode: 503, body: body, headers: [:])
                == .http(statusCode: 503, message: "Internal error")
        )
        #expect(
            LinearClientError.forHTTPResponse(statusCode: 502, body: Data("<html>".utf8), headers: [:])
                == .http(statusCode: 502, message: nil)
        )
    }

    @Test func parsesLinearsErrorExtensions() {
        let details = LinearGraphQLErrorDetail.parse(responseBody: Self.unauthorizedBody)
        #expect(details == [
            LinearGraphQLErrorDetail(
                message: "Authentication required, not authenticated",
                code: "AUTHENTICATION_ERROR",
                type: "authentication error",
                userPresentableMessage: "You need to authenticate to access this operation."
            ),
        ])
        #expect(LinearGraphQLErrorDetail.parse(responseBody: Data("not json".utf8)).isEmpty)
    }
}
