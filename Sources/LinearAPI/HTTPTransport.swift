import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Sends one HTTP request. Tests swap in a fake; the app uses `URLSessionTransport`.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// `URLSession` transport that keeps nothing on disk.
///
/// The token endpoint answers with tokens in the body, and API requests carry
/// the bearer token. `URLSession.shared` would write both into its on-disk
/// cache (`Cache.db`), so this transport uses an ephemeral session with
/// caching and cookies turned off.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = URLSessionTransport.makeEphemeralSession()) {
        self.session = session
    }

    public static func makeEphemeralSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

/// Adds `Authorization: Bearer …` from a `TokenStore` to every request.
///
/// A token close to expiry is refreshed before the request goes out. A 401
/// triggers one refresh and one retry; a second 401 is returned to the caller.
public struct AuthorizedTransport: HTTPTransport {
    public let tokenStore: TokenStore
    public let base: any HTTPTransport

    public init(tokenStore: TokenStore, base: any HTTPTransport) {
        self.tokenStore = tokenStore
        self.base = base
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let token = try await tokenStore.accessToken()
        let first = try await base.send(Self.authorize(request, with: token))
        guard first.1.statusCode == 401 else {
            return first
        }
        let replacement = try await tokenStore.accessToken(replacingRejected: token)
        return try await base.send(Self.authorize(request, with: replacement))
    }

    private static func authorize(_ request: URLRequest, with token: String) -> URLRequest {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }
}
