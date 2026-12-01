import Foundation
import LinearAPI
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Sends GitHub REST requests with the connected user's token.
///
/// Adds `Authorization: Bearer …`, plus the JSON `Accept` header and
/// `X-GitHub-Api-Version` when the caller didn't set them (a diff request
/// keeps its own `Accept`). A token close to expiry is refreshed before the
/// request goes out. A 401 triggers one refresh and one retry; a second 401
/// is returned to the caller. Without a connected account it throws
/// `GitHubTokenStoreError.notConnected`, which the review pane shows as the
/// connect prompt.
public struct GitHubAuthorizedTransport: HTTPTransport {
    public let tokenStore: GitHubTokenStore
    public let base: any HTTPTransport

    public init(tokenStore: GitHubTokenStore, base: any HTTPTransport) {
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

    /// Sets the headers every GitHub REST request carries.
    static func prepare(_ request: inout URLRequest, token: String) {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if request.value(forHTTPHeaderField: "Accept") == nil {
            request.setValue(GitHubEndpoint.jsonAccept, forHTTPHeaderField: "Accept")
        }
        if request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == nil {
            request.setValue(GitHubAuthEndpoint.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        }
    }

    private static func authorize(_ request: URLRequest, with token: String) -> URLRequest {
        var request = request
        prepare(&request, token: token)
        return request
    }
}
