import Foundation
import LinearAPI
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Loads both Reviews tabs from GitHub's search API.
///
/// Each tab pages through `GET /search/issues` 100 results at a time, up to
/// GitHub's 1,000-result cap. The first page of a complete result keeps its
/// `ETag`. The next poll sends it as `If-None-Match`, and a `304 Not
/// Modified` reuses the last list. Results are sorted by last update, so
/// any change to a listed pull request, or one joining or leaving the list,
/// changes the first page. A signed-in `304` does not count against
/// GitHub's primary rate limit.
///
/// The transport adds the token: in the app it is `GitHubAuthorizedTransport`,
/// which refreshes an expiring token and throws
/// `GitHubTokenStoreError.notConnected` when GitHub isn't connected.
public actor GitHubReviewClient: ReviewFetching {
    private let transport: any HTTPTransport
    private let base: URL
    private let now: @Sendable () -> Date
    private var cache: [ReviewTab: CachedSearch] = [:]

    public init(
        transport: any HTTPTransport,
        base: URL = GitHubEndpoint.apiBase,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.base = base
        self.now = now
    }

    public func fetchReviews() async throws -> ReviewFetchResult {
        var meter = RequestMeter()
        let requested: SearchOutcome
        let authored: SearchOutcome
        do {
            requested = try await search(.reviewRequested, meter: &meter)
            authored = try await search(.authored, meter: &meter)
        } catch GitHubTokenStoreError.notConnected {
            cache = [:]
            throw ReviewFetchError.notConnected
        }
        return ReviewFetchResult(
            reviewRequested: requested.pullRequests,
            authored: authored.pullRequests,
            budget: meter.budget,
            requestCount: meter.count,
            changed: requested.changed || authored.changed
        )
    }

    /// Forgets saved `ETag`s, for example after the GitHub account changes.
    public func resetCache() {
        cache = [:]
    }

    private func search(
        _ tab: ReviewTab,
        meter: inout RequestMeter
    ) async throws -> SearchOutcome {
        let cached = cache[tab]
        var pullRequests: [ReviewPullRequest] = []
        var keys = Set<PullRequestKey>()
        var firstETag: String?
        var incomplete = false
        var page = 1
        while true {
            let etag = page == 1 ? cached?.etag : nil
            guard let request = PullRequestSearch.request(
                for: tab,
                page: page,
                etag: etag,
                base: base
            ) else {
                throw ReviewFetchError.decoding("Could not build the GitHub search URL.")
            }
            let (data, response) = try await transport.send(request)
            let headers = response.stringHeaders
            meter.record(headers)
            if response.statusCode == 304, let cached, etag != nil {
                return SearchOutcome(pullRequests: cached.pullRequests, changed: false)
            }
            try check(status: response.statusCode, headers: headers, data: data)
            let result: PullRequestSearchPage
            do {
                result = try PullRequestSearchDecoder.decode(data)
            } catch let error as GitHubDecodingError {
                throw ReviewFetchError.decoding(error.message)
            }
            if page == 1 {
                firstETag = header("etag", in: headers)
            }
            incomplete = incomplete || result.incompleteResults
            for pullRequest in result.pullRequests where keys.insert(pullRequest.key).inserted {
                pullRequests.append(pullRequest)
            }
            let reachable = min(result.totalCount, PullRequestSearch.maxResults)
            if result.itemCount == 0 || page * PullRequestSearch.pageSize >= reachable {
                break
            }
            page += 1
        }
        // An incomplete search (GitHub timed out) is not cached, so the next
        // poll asks again instead of getting a 304 for a partial list.
        cache[tab] = incomplete ? nil : firstETag.map { CachedSearch(etag: $0, pullRequests: pullRequests) }
        return SearchOutcome(pullRequests: pullRequests, changed: true)
    }

    private func check(status: Int, headers: [String: String], data: Data) throws {
        if (200 ..< 300).contains(status) {
            return
        }
        let message = PullRequestSearchDecoder.message(from: data)
        if status == 401 {
            throw ReviewFetchError.unauthorized
        }
        if GitHubRateLimitHeaders.isRateLimited(status: status, headers: headers, message: message) {
            throw ReviewFetchError.rateLimited(
                retryAfter: GitHubRateLimitHeaders.retryAfter(from: headers, now: now()),
                budget: GitHubRateLimitHeaders.budget(from: headers)
            )
        }
        throw ReviewFetchError.http(status: status, message: message ?? "")
    }

    private func header(_ name: String, in headers: [String: String]) -> String? {
        headers.first { $0.key.lowercased() == name }?.value
    }
}

private struct CachedSearch: Sendable {
    var etag: String
    var pullRequests: [ReviewPullRequest]
}

private struct SearchOutcome {
    var pullRequests: [ReviewPullRequest]
    var changed: Bool
}

private struct RequestMeter {
    var count = 0
    var budget: GitHubRateBudget?

    mutating func record(_ headers: [String: String]) {
        count += 1
        if let reported = GitHubRateLimitHeaders.budget(from: headers) {
            budget = reported
        }
    }
}

extension HTTPURLResponse {
    /// Header fields as plain strings, for the header readers.
    var stringHeaders: [String: String] {
        var headers: [String: String] = [:]
        for (key, value) in allHeaderFields {
            headers[String(describing: key)] = String(describing: value)
        }
        return headers
    }
}
