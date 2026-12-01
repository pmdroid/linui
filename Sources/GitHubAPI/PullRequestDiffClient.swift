import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Everything the diff pane loads for one pull request.
public struct PullRequestSnapshot: Equatable, Sendable {
    public var ref: PullRequestRef
    public var metadata: PullRequestMetadata
    public var files: [PullRequestFile]
    public var comments: [ReviewComment]
    public var reviews: [PullRequestReview]
    /// Set when the file list stopped at the page cap. GitHub lists at most
    /// 3,000 files.
    public var filesTruncated: Bool

    public init(
        ref: PullRequestRef,
        metadata: PullRequestMetadata,
        files: [PullRequestFile],
        comments: [ReviewComment],
        reviews: [PullRequestReview],
        filesTruncated: Bool = false
    ) {
        self.ref = ref
        self.metadata = metadata
        self.files = files
        self.comments = comments
        self.reviews = reviews
        self.filesTruncated = filesTruncated
    }
}

/// Loads a pull request for the read-only diff pane over GitHub's REST API.
///
/// It reads the pull request first, so a missing or forbidden repository
/// fails after one request. Files, review comments and reviews then load in
/// parallel, 100 per page, following the `Link: rel="next"` header.
///
/// The token is optional: public repositories load without one (GitHub
/// allows 60 anonymous requests an hour). Requests carry no cookies and
/// nothing is cached on disk.
public struct PullRequestDiffClient: Sendable {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Returns the GitHub token, or nil to load anonymously.
    public typealias TokenProvider = @Sendable () async throws -> String?

    public static let apiVersion = "2022-11-28"
    public static let pageSize = 100
    /// GitHub's files endpoint stops at 3,000 files, which is 30 pages.
    public static let maxPages = 30

    private let base: URL
    private let token: TokenProvider
    private let send: Send
    private let now: @Sendable () -> Date

    public init(
        base: URL = GitHubEndpoint.apiBase,
        token: @escaping TokenProvider = { nil },
        send: @escaping Send = PullRequestDiffClient.ephemeralSend(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.base = base
        self.token = token
        self.send = send
        self.now = now
    }

    public func load(_ ref: PullRequestRef) async throws(PullRequestLoadError) -> PullRequestSnapshot {
        let token: String?
        do {
            token = try await self.token().flatMap { $0.isEmpty ? nil : $0 }
        } catch {
            throw .unauthorized
        }
        let context = RequestContext(base: base, token: token, send: send, now: now)
        let pull = try await context.get(ref.pullsPath)
        let metadata: PullRequestMetadata
        do {
            metadata = try PullRequestDetailsDecoder.metadata(pull)
        } catch {
            throw .decoding("GitHub's pull request response was not readable.")
        }
        async let files = context.pages("\(ref.pullsPath)/files", decode: PullRequestFilesDecoder.decode)
        async let comments = context.pages(
            "\(ref.pullsPath)/comments",
            decode: PullRequestDetailsDecoder.reviewComments
        )
        async let reviews = context.pages(
            "\(ref.pullsPath)/reviews",
            decode: PullRequestDetailsDecoder.reviews
        )
        do {
            let loadedFiles = try await files
            return try await PullRequestSnapshot(
                ref: ref,
                metadata: metadata,
                files: loadedFiles.items,
                comments: comments.items,
                reviews: reviews.items,
                filesTruncated: loadedFiles.truncated
            )
        } catch let error as PullRequestLoadError {
            throw error
        } catch {
            throw .network(error.localizedDescription)
        }
    }

    /// Sends through an ephemeral `URLSession` with caching and cookies off,
    /// because requests carry the GitHub token.
    public static func ephemeralSend() -> Send {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return (data, http)
        }
    }
}

private struct PagedResult<Item: Sendable>: Sendable {
    var items: [Item]
    var truncated: Bool
}

private struct RequestContext: Sendable {
    var base: URL
    var token: String?
    var send: PullRequestDiffClient.Send
    var now: @Sendable () -> Date

    func get(_ path: String) async throws(PullRequestLoadError) -> Data {
        try await get(url(path, query: []))
    }

    func pages<Item: Sendable>(
        _ path: String,
        decode: (Data) throws -> [Item]
    ) async throws(PullRequestLoadError) -> PagedResult<Item> {
        var items: [Item] = []
        var next: URL? = url(
            path,
            query: [URLQueryItem(name: "per_page", value: "\(PullRequestDiffClient.pageSize)")]
        )
        var pages = 0
        while let pageURL = next, pages < PullRequestDiffClient.maxPages {
            let (data, response) = try await fetch(pageURL)
            do {
                try items += decode(data)
            } catch {
                throw .decoding("GitHub's response for \(path) was not readable.")
            }
            next = GitHubLinkHeader.nextURL(response.value(forHTTPHeaderField: "Link"))
            pages += 1
        }
        return PagedResult(items: items, truncated: next != nil)
    }

    private func get(_ url: URL) async throws(PullRequestLoadError) -> Data {
        try await fetch(url).0
    }

    private func fetch(_ url: URL) async throws(PullRequestLoadError) -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.setValue(GitHubEndpoint.jsonAccept, forHTTPHeaderField: "Accept")
        request.setValue(PullRequestDiffClient.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await send(request)
        } catch {
            throw .network(error.localizedDescription)
        }
        if let failure = PullRequestLoadError(
            status: response.statusCode,
            headers: { response.value(forHTTPHeaderField: $0) },
            body: data,
            signedIn: token != nil,
            now: now()
        ) {
            throw failure
        }
        return (data, response)
    }

    private func url(_ path: String, query: [URLQueryItem]) -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + path
        components.queryItems = query.isEmpty ? nil : query
        return components.url ?? base
    }
}

/// Reads GitHub's pagination header:
/// `<https://api.github.com/…&page=2>; rel="next", <…&page=5>; rel="last"`.
public enum GitHubLinkHeader {
    public static func nextURL(_ header: String?) -> URL? {
        guard let header else {
            return nil
        }
        for part in header.split(separator: ",") {
            let pieces = part.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let target = pieces.first, target.hasPrefix("<"), target.hasSuffix(">") else {
                continue
            }
            let isNext = pieces.dropFirst()
                .contains { $0.replacingOccurrences(of: " ", with: "") == "rel=\"next\"" }
            if isNext {
                return URL(string: String(target.dropFirst().dropLast()))
            }
        }
        return nil
    }
}
