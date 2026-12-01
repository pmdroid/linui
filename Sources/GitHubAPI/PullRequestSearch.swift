import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// `GET /search/issues` requests for the two Reviews tabs.
///
/// `review-requested:@me` matches open pull requests that still wait for my
/// review, whether I or one of my teams was asked. GitHub drops a pull
/// request from it once I submit a review. `user-review-requested:@me`
/// matches only the ones that name me, which tells team requests apart
/// (docs/review-requests.md). Results are sorted by last update so that any
/// change to a listed pull request changes the first page.
public enum PullRequestSearch {
    /// Largest page GitHub's search allows.
    public static let pageSize = 100
    /// GitHub's search returns at most 1,000 results per query.
    public static let maxResults = 1000

    public static func query(for tab: ReviewTab) -> String {
        switch tab {
        case .reviewRequested:
            "is:pr is:open archived:false review-requested:@me"
        case .authored:
            "is:pr is:open archived:false author:@me"
        }
    }

    /// Open pull requests that ask me personally, not only one of my teams.
    public static let directReviewQuery = "is:pr is:open archived:false user-review-requested:@me"

    public static func url(for tab: ReviewTab, page: Int, base: URL = GitHubEndpoint.apiBase) -> URL? {
        url(query: query(for: tab), page: page, base: base)
    }

    public static func url(query: String, page: Int, base: URL = GitHubEndpoint.apiBase) -> URL? {
        var components = URLComponents(
            url: base.appendingPathComponent("search/issues"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "per_page", value: String(pageSize)),
            URLQueryItem(name: "page", value: String(page)),
        ]
        return components?.url
    }

    /// The request without `Authorization`: send it through
    /// `GitHubAuthorizedTransport`, which adds the token.
    public static func request(
        for tab: ReviewTab,
        page: Int,
        etag: String? = nil,
        base: URL = GitHubEndpoint.apiBase
    ) -> URLRequest? {
        request(query: query(for: tab), page: page, etag: etag, base: base)
    }

    public static func request(
        query: String,
        page: Int,
        etag: String? = nil,
        base: URL = GitHubEndpoint.apiBase
    ) -> URLRequest? {
        guard let url = url(query: query, page: page, base: base) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(GitHubEndpoint.jsonAccept, forHTTPHeaderField: "Accept")
        request.setValue(GitHubAuthEndpoint.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(GitHubEndpoint.userAgent, forHTTPHeaderField: "User-Agent")
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        return request
    }
}

public extension GitHubEndpoint {
    /// GitHub rejects API requests without a User-Agent.
    static let userAgent = "LinUI"
}

/// One page of `GET /search/issues`.
public struct PullRequestSearchPage: Equatable, Sendable {
    public var totalCount: Int
    /// True when GitHub's search timed out and the page may miss matches.
    public var incompleteResults: Bool
    public var pullRequests: [ReviewPullRequest]
    /// Items the page held, including any that were not pull requests.
    public var itemCount: Int

    public init(totalCount: Int, incompleteResults: Bool, pullRequests: [ReviewPullRequest], itemCount: Int) {
        self.totalCount = totalCount
        self.incompleteResults = incompleteResults
        self.pullRequests = pullRequests
        self.itemCount = itemCount
    }
}

public enum PullRequestSearchDecoder {
    public static func decode(_ data: Data) throws -> PullRequestSearchPage {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let wire: WireSearch
        do {
            wire = try decoder.decode(WireSearch.self, from: data)
        } catch {
            throw GitHubDecodingError(message: "Could not decode the pull request search.")
        }
        return PullRequestSearchPage(
            totalCount: wire.totalCount,
            incompleteResults: wire.incompleteResults ?? false,
            pullRequests: wire.items.compactMap(ReviewPullRequest.init(wire:)),
            itemCount: wire.items.count
        )
    }

    /// GitHub's error body (`{"message": "..."}`), when there is one.
    public static func message(from data: Data) -> String? {
        try? JSONDecoder().decode(WireMessage.self, from: data).message
    }
}

private struct WireSearch: Decodable {
    var totalCount: Int
    var incompleteResults: Bool?
    var items: [WireItem]

    enum CodingKeys: String, CodingKey {
        case totalCount = "total_count"
        case incompleteResults = "incomplete_results"
        case items
    }
}

private struct WireItem: Decodable {
    var title: String
    var htmlURL: String
    var user: WireUser?
    var draft: Bool?
    var createdAt: Date
    var updatedAt: Date
    var comments: Int?
    var labels: [WireLabel]?
    var pullRequest: WirePullRequestMarker?

    enum CodingKeys: String, CodingKey {
        case title
        case htmlURL = "html_url"
        case user
        case draft
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case comments
        case labels
        case pullRequest = "pull_request"
    }
}

private struct WireUser: Decodable {
    var login: String
    var avatarURL: String?

    enum CodingKeys: String, CodingKey {
        case login
        case avatarURL = "avatar_url"
    }
}

private struct WireLabel: Decodable {
    var name: String
    var color: String?
}

private struct WirePullRequestMarker: Decodable {}

private struct WireMessage: Decodable {
    var message: String
}

private extension ReviewPullRequest {
    /// Nil for search items that are issues, not pull requests.
    init?(wire: WireItem) {
        guard wire.pullRequest != nil, let key = PullRequestKey(urlString: wire.htmlURL) else {
            return nil
        }
        let login = wire.user?.login ?? "ghost"
        self.init(
            key: key,
            title: wire.title,
            author: Person(
                id: login,
                displayName: login,
                avatarURL: wire.user?.avatarURL.flatMap(URL.init(string:))
            ),
            isDraft: wire.draft ?? false,
            createdAt: wire.createdAt,
            updatedAt: wire.updatedAt,
            commentCount: wire.comments ?? 0,
            labels: (wire.labels ?? []).map { IssueLabel(name: $0.name, color: "#" + ($0.color ?? "8A8F98")) }
        )
    }
}
