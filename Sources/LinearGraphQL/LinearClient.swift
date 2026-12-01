import Apollo
import ApolloAPI
import Foundation
import LinearAPI
import LinUICore

/// Typed client for Linear's GraphQL API.
///
/// Built from a `TokenStore`, every request goes through `AuthorizedTransport`: it carries
/// `Authorization: Bearer`, a token near expiry is refreshed first, and a 401 triggers one refresh
/// and retry. Signed out, requests fail with `TokenStoreError.signedOut` before anything is sent.
/// Other failures arrive as `LinearClientError`: `.unauthorized` for a 401 that survived the retry
/// or an `AUTHENTICATION_ERROR`, `.rateLimited` for 429 or `RATELIMITED`. The rate-limit headers
/// of the most recent response are in ``latestRateLimit``.
///
/// Operations are generated from `GraphQL/Operations` by `mise run codegen`, for example
/// `LinearSchema.InboxQuery` and `LinearSchema.UpdateNotificationMutation`.
public final class LinearClient: Sendable {
    /// The underlying Apollo client, for watchers and direct cache access.
    public let apollo: ApolloClient
    private let rateLimits: RateLimitTracker

    /// A client for the signed-in user. `transport` defaults to an ephemeral `URLSession`.
    public convenience init(
        tokenStore: TokenStore,
        transport: any HTTPTransport = URLSessionTransport(),
        endpoint: URL = LinearEndpoint.graphql,
        store: ApolloStore = ApolloStore(cache: InMemoryNormalizedCache())
    ) {
        self.init(
            transport: AuthorizedTransport(tokenStore: tokenStore, base: transport),
            endpoint: endpoint,
            store: store
        )
    }

    /// A client that sends through `transport` as is. It must add authorization itself.
    public init(
        transport: any HTTPTransport,
        endpoint: URL = LinearEndpoint.graphql,
        store: ApolloStore = ApolloStore(cache: InMemoryNormalizedCache()),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let rateLimits = RateLimitTracker()
        let networkTransport = RequestChainNetworkTransport(
            urlSession: LinearApolloSession(transport: transport, rateLimits: rateLimits, now: now),
            interceptorProvider: LinearInterceptorProvider(),
            store: store,
            endpointURL: endpoint
        )
        apollo = ApolloClient(
            networkTransport: networkTransport,
            store: store,
            clientAwarenessMetadata: .none
        )
        self.rateLimits = rateLimits
    }

    /// Rate-limit headers from the most recent response that had them.
    public var latestRateLimit: RateLimitSnapshot? {
        get async { await rateLimits.latest }
    }

    /// Runs a query. Defaults to the network, since the inbox must reflect the server.
    ///
    /// Returns the data even when the response also lists field errors (Linear answers partially);
    /// throws `.graphQL` only when there is no data at all.
    public func fetch<Query: GraphQLQuery>(
        _ query: Query,
        cachePolicy: CachePolicy.Query.SingleResponse = .networkOnly
    ) async throws -> Query.Data where Query.ResponseFormat == SingleResponseFormat {
        try await unwrap(apollo.fetch(query: query, cachePolicy: cachePolicy))
    }

    /// Runs a mutation, such as marking a notification read.
    public func perform<Mutation: GraphQLMutation>(
        _ mutation: Mutation
    ) async throws -> Mutation.Data where Mutation.ResponseFormat == SingleResponseFormat {
        try await unwrap(apollo.perform(mutation: mutation))
    }

    private func unwrap<Operation: GraphQLOperation>(
        _ response: GraphQLResponse<Operation>
    ) async throws -> Operation.Data {
        let errors = (response.errors ?? []).map(LinearGraphQLErrorDetail.init)
        let rateLimit = await RateLimitedError(retryAfter: nil, snapshot: rateLimits.latest)
        if let error = LinearClientError(graphQLErrors: errors, rateLimit: rateLimit) {
            throw error
        }
        guard let data = response.data else {
            throw LinearClientError.graphQL(errors)
        }
        return data
    }
}
