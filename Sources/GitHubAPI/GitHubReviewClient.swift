import Foundation
import LinearAPI
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Loads both Reviews tabs from GitHub's search API, plus
/// `user-review-requested:@me` to tell personal review requests from team
/// ones. A failed or partial third search doesn't fail the poll: the
/// requests just stay unclassified (`directReviewRequested` is nil).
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
    /// Keyed by search query.
    private var cache: [String: CachedSearch] = [:]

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
        let direct: SearchOutcome?
        do {
            requested = try await search(PullRequestSearch.query(for: .reviewRequested), meter: &meter)
            authored = try await search(PullRequestSearch.query(for: .authored), meter: &meter)
            direct = try await directSearch(meter: &meter)
        } catch GitHubTokenStoreError.notConnected {
            cache = [:]
            throw ReviewFetchError.notConnected
        }
        return ReviewFetchResult(
            reviewRequested: requested.pullRequests,
            authored: authored.pullRequests,
            directReviewRequested: direct.flatMap { $0.isComplete ? Set($0.pullRequests.map(\.key)) : nil },
            budget: meter.budget,
            requestCount: meter.count,
            // The direct list is a subset of the review-requested one, and the
            // queue is rebuilt on every poll, so it doesn't count as a change.
            changed: requested.changed || authored.changed
        )
    }

    /// Nil when GitHub answered with an error: the poll still shows the
    /// list, without telling team requests apart.
    private func directSearch(meter: inout RequestMeter) async throws -> SearchOutcome? {
        do {
            return try await search(PullRequestSearch.directReviewQuery, meter: &meter)
        } catch GitHubTokenStoreError.notConnected {
            throw GitHubTokenStoreError.notConnected
        } catch is ReviewFetchError {
            return nil
        }
    }

    /// Forgets saved `ETag`s, for example after the GitHub account changes.
    public func resetCache() {
        cache = [:]
    }

    private func search(
        _ query: String,
        meter: inout RequestMeter
    ) async throws -> SearchOutcome {
        let cached = cache[query]
        var pullRequests: [ReviewPullRequest] = []
        var keys = Set<PullRequestKey>()
        var firstETag: String?
        var incomplete = false
        var capped = false
        var page = 1
        while true {
            let etag = page == 1 ? cached?.etag : nil
            guard let request = PullRequestSearch.request(
                query: query,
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
                return SearchOutcome(
                    pullRequests: cached.pullRequests,
                    changed: false,
                    isComplete: cached.isComplete
                )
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
            capped = capped || result.totalCount > PullRequestSearch.maxResults
            let reachable = min(result.totalCount, PullRequestSearch.maxResults)
            if result.itemCount == 0 || page * PullRequestSearch.pageSize >= reachable {
                break
            }
            page += 1
        }
        // An incomplete search (GitHub timed out) is not cached, so the next
        // poll asks again instead of getting a 304 for a partial list.
        cache[query] = incomplete ? nil : firstETag.map {
            CachedSearch(etag: $0, pullRequests: pullRequests, isComplete: !capped)
        }
        return SearchOutcome(pullRequests: pullRequests, changed: true, isComplete: !incomplete && !capped)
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
    /// False when the search hit GitHub's 1,000-result cap.
    var isComplete: Bool
}

private struct SearchOutcome {
    var pullRequests: [ReviewPullRequest]
    var changed: Bool
    /// False when GitHub timed out or the results passed the 1,000 cap, so
    /// the list may miss pull requests.
    var isComplete: Bool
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
