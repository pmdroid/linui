import Foundation
import LinearAPI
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
    /// CI on the head commit. Nil when there are no check runs or they
    /// couldn't be read.
    public var checks: PullRequestChecks?

    public init(
        ref: PullRequestRef,
        metadata: PullRequestMetadata,
        files: [PullRequestFile],
        comments: [ReviewComment],
        reviews: [PullRequestReview],
        filesTruncated: Bool = false,
        checks: PullRequestChecks? = nil
    ) {
        self.ref = ref
        self.metadata = metadata
        self.files = files
        self.comments = comments
        self.reviews = reviews
        self.filesTruncated = filesTruncated
        self.checks = checks
    }
}

/// Loads a pull request for the read-only diff pane over GitHub's REST API.
///
/// It reads the pull request first, so a missing or forbidden repository
/// fails after one request. Files, review comments and reviews then load in
/// parallel, 100 per page, following the `Link: rel="next"` header, along
/// with the head commit's check runs, which may fail without failing the load.
///
/// The transport adds the token: in the app it is `GitHubAuthorizedTransport`,
/// which refreshes an expiring token, retries a 401 once, and throws
/// `GitHubTokenStoreError.notConnected` without an account. That error
/// becomes `PullRequestLoadError.notConnected`.
public struct PullRequestDiffClient: Sendable {
    public static let pageSize = 100
    /// GitHub's files endpoint stops at 3,000 files, which is 30 pages.
    public static let maxPages = 30

    private let transport: any HTTPTransport
    private let base: URL
    private let now: @Sendable () -> Date

    public init(
        transport: any HTTPTransport,
        base: URL = GitHubEndpoint.apiBase,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.base = base
        self.now = now
    }

    public func summary(_ ref: PullRequestRef) async throws(PullRequestLoadError)
        -> (metadata: PullRequestMetadata, checks: PullRequestChecks?)
    {
        let context = RequestContext(base: base, transport: transport, now: now)
        let metadata = try await context.metadata(ref)
        return await (metadata, context.checks(ref, sha: metadata.headSHA))
    }

    public func load(_ ref: PullRequestRef) async throws(PullRequestLoadError) -> PullRequestSnapshot {
        let context = RequestContext(base: base, transport: transport, now: now)
        let metadata = try await context.metadata(ref)
        async let files = context.pages("\(ref.pullsPath)/files", decode: PullRequestFilesDecoder.decode)
        async let comments = context.pages(
            "\(ref.pullsPath)/comments",
            decode: PullRequestDetailsDecoder.reviewComments
        )
        async let reviews = context.pages(
            "\(ref.pullsPath)/reviews",
            decode: PullRequestDetailsDecoder.reviews
        )
        async let checks = context.checks(ref, sha: metadata.headSHA)
        do {
            let loadedFiles = try await files
            return try await PullRequestSnapshot(
                ref: ref,
                metadata: metadata,
                files: loadedFiles.items,
                comments: comments.items,
                reviews: reviews.items,
                filesTruncated: loadedFiles.truncated,
                checks: checks
            )
        } catch let error as PullRequestLoadError {
            throw error
        } catch {
            throw .network(error.localizedDescription)
        }
    }

    public func fileText(_ ref: PullRequestRef, path: String, sha: String) async throws(PullRequestLoadError)
        -> String
    {
        let context = RequestContext(base: base, transport: transport, now: now)
        return try await context.fileText(ref, path: path, sha: sha)
    }

    /// The pull request's commits, oldest first. The diff pane doesn't need
    /// them; Ask Codex sends their messages to the agent. GitHub lists at
    /// most 250 commits here.
    public func commits(_ ref: PullRequestRef) async throws(PullRequestLoadError) -> [PullRequestCommit] {
        let context = RequestContext(base: base, transport: transport, now: now)
        return try await context.pages("\(ref.pullsPath)/commits", decode: PullRequestCommitsDecoder.decode)
            .items
    }
}

private struct PagedResult<Item: Sendable>: Sendable {
    var items: [Item]
    var truncated: Bool
}

private struct RequestContext: Sendable {
    var base: URL
    var transport: any HTTPTransport
    var now: @Sendable () -> Date

    func metadata(_ ref: PullRequestRef) async throws(PullRequestLoadError) -> PullRequestMetadata {
        let pull = try await get(ref.pullsPath)
        do {
            return try PullRequestDetailsDecoder.metadata(pull)
        } catch {
            throw .decoding("GitHub's pull request response was not readable.")
        }
    }

    func get(_ path: String) async throws(PullRequestLoadError) -> Data {
        try await fetch(url(path, query: [])).0
    }

    func fileText(
        _ ref: PullRequestRef,
        path: String,
        sha: String
    ) async throws(PullRequestLoadError) -> String {
        let endpoint = "/repos/\(ref.owner)/\(ref.repo)/contents/\(path)"
        let fileURL = url(endpoint, query: [URLQueryItem(name: "ref", value: sha)])
        let data = try await fetch(fileURL, accept: "application/vnd.github.raw+json").0
        guard let text = String(bytes: data, encoding: .utf8) else {
            throw .decoding("The file is not UTF-8 text.")
        }
        return text
    }

    /// The check runs on `sha`, or nil when there are none or they can't be
    /// read, for example without the Checks permission.
    func checks(_ ref: PullRequestRef, sha: String?) async -> PullRequestChecks? {
        guard let sha, !sha.isEmpty else {
            return nil
        }
        let path = "/repos/\(ref.owner)/\(ref.repo)/commits/\(sha)/check-runs"
        let query = [URLQueryItem(name: "per_page", value: "\(PullRequestDiffClient.pageSize)")]
        guard let response = try? await fetch(url(path, query: query)) else {
            return nil
        }
        return (try? PullRequestChecksDecoder.decode(response.0)) ?? nil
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

    private func fetch(
        _ url: URL,
        accept: String = GitHubEndpoint.jsonAccept
    ) async throws(PullRequestLoadError)
        -> (Data, HTTPURLResponse)
    {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(GitHubAuthEndpoint.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch GitHubTokenStoreError.notConnected {
            throw .notConnected
        } catch {
            throw .network(error.localizedDescription)
        }
        if let failure = PullRequestLoadError(
            status: response.statusCode,
            headers: { response.value(forHTTPHeaderField: $0) },
            body: data,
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
