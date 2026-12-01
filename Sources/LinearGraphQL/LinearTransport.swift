import Apollo
import ApolloAPI
import Foundation
import LinearAPI
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Apollo's default chain without automatic persisted queries, which Linear does not support, and
/// without Apollo's status-code interceptor: `LinearApolloSession` maps statuses itself.
struct LinearInterceptorProvider: InterceptorProvider {
    func graphQLInterceptors(
        for _: some GraphQLOperation
    ) -> [any GraphQLInterceptor] {
        [MaxRetryInterceptor()]
    }

    func httpInterceptors(
        for _: some GraphQLOperation
    ) -> [any HTTPInterceptor] {
        []
    }
}

/// The network edge of the Apollo chain. Sends through an `HTTPTransport` (in the app,
/// `AuthorizedTransport`, which adds the bearer token and refreshes it on a 401), records the
/// rate-limit headers, and turns 401, 429 and other failures into `LinearClientError` before
/// Apollo parses anything. Linear does not stream, so the body arrives as one chunk.
struct LinearApolloSession: ApolloURLSession {
    let transport: any HTTPTransport
    let rateLimits: RateLimitTracker
    let now: @Sendable () -> Date

    func chunks(for request: URLRequest) async throws -> (any AsyncChunkSequence, URLResponse) {
        try Task.checkCancellation()
        let (body, response) = try await transport.send(request)
        let headers = response.stringHeaders
        await rateLimits.record(RateLimitHeaders.snapshot(from: headers))
        if let error = LinearClientError.forHTTPResponse(
            statusCode: response.statusCode,
            body: body,
            headers: headers,
            now: now()
        ) {
            throw error
        }
        return (SingleChunkSequence(data: body), response)
    }
}

/// Keeps the rate-limit headers of the most recent response that had them.
actor RateLimitTracker {
    private(set) var latest: RateLimitSnapshot?

    func record(_ snapshot: RateLimitSnapshot?) {
        if let snapshot {
            latest = snapshot
        }
    }
}

/// A complete, non-multipart response body as Apollo's chunk stream.
struct SingleChunkSequence: AsyncChunkSequence {
    typealias Element = Data

    let data: Data

    func makeAsyncIterator() -> Iterator {
        Iterator(data: data)
    }

    struct Iterator: AsyncIteratorProtocol {
        var data: Data?

        mutating func next() async throws -> Data? {
            defer { data = nil }
            return data
        }
    }
}

extension HTTPURLResponse {
    var stringHeaders: [String: String] {
        var headers: [String: String] = [:]
        for (name, value) in allHeaderFields {
            if let name = name as? String {
                headers[name] = "\(value)"
            }
        }
        return headers
    }
}

extension LinearGraphQLErrorDetail {
    init(_ error: GraphQLError) {
        let extensions = error.extensions
        self.init(
            message: error.message ?? "",
            code: extensions?["code"] as? String,
            type: extensions?["type"] as? String,
            userPresentableMessage: extensions?["userPresentableMessage"] as? String
        )
    }
}
