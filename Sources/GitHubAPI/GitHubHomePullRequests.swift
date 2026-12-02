import Foundation
import LinearAPI
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct GitHubHomePullRequests: Sendable {
    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport) {
        self.transport = transport
    }

    public func recentMerges(since: Date) async throws -> [ReviewPullRequest] {
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        let query = "is:pr is:merged archived:false author:@me merged:>=\(day.string(from: since))"
        var results: [ReviewPullRequest] = []
        for page in 1 ... (PullRequestSearch.maxResults / PullRequestSearch.pageSize) {
            guard let request = PullRequestSearch.request(query: query, page: page) else { break }
            let data = try await send(request)
            let result = try PullRequestSearchDecoder.decode(data)
            results += result.pullRequests
            if page * PullRequestSearch.pageSize >= result.totalCount || result.itemCount == 0 {
                break
            }
        }
        return results
    }

    public func fetch(
        keys: Set<PullRequestKey>, rows: [PullRequestKey: ReviewRow]
    ) async throws -> [HomePullRequest] {
        let sorted = keys.sorted { $0.id < $1.id }
        var result: [HomePullRequest] = []
        for start in stride(from: 0, to: sorted.count, by: 25) {
            try Task.checkCancellation()
            let batch = Array(sorted[start ..< min(start + 25, sorted.count)])
            let details = try await fetchBatch(batch)
            for (index, key) in batch.enumerated() {
                if let detail = (details["pr\(index)"] ?? nil)?.pullRequest, let state = detail.homeState {
                    var row = rows[key] ?? ReviewRow(pullRequest: detail.model(key), tab: .authored)
                    row.pullRequest = detail.model(key)
                    result.append(HomePullRequest(row: row, state: state))
                }
            }
        }
        return result
    }

    private func fetchBatch(_ batch: [PullRequestKey]) async throws -> [String: Repository?] {
        let fields = try batch.enumerated().map { index, key in
            let owner = try Self.literal(key.owner)
            let repo = try Self.literal(key.repo)
            return """
            pr\(index): repository(owner: \(owner), name: \(repo)) {
              pullRequest(number: \(key.number)) {
                title state isDraft updatedAt createdAt mergedAt reviewDecision
                author { login }
                mergeQueueEntry { position }
                commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
              }
            }
            """
        }
        var request = URLRequest(url: GitHubEndpoint.apiBase.appendingPathComponent("graphql"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(GitHubEndpoint.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONEncoder().encode(["query": "{\n" + fields.joined(separator: "\n") + "\n}"])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope = try await decoder.decode(Envelope.self, from: send(request))
        guard let data = envelope.data else {
            throw GitHubDecodingError(message: "GitHub could not load pull request status.")
        }
        return data
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await transport.send(request)
        let message = PullRequestSearchDecoder.message(from: data)
        let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, field in
            result[String(describing: field.key)] = String(describing: field.value)
        }
        let status = response.statusCode
        if GitHubRateLimitHeaders.isRateLimited(status: status, headers: headers, message: message) {
            throw ReviewFetchError.rateLimited(
                retryAfter: GitHubRateLimitHeaders.retryAfter(from: headers, now: Date()),
                budget: GitHubRateLimitHeaders.budget(from: headers)
            )
        }
        guard (200 ..< 300).contains(status) else {
            throw ReviewFetchError.http(status: status, message: message ?? "")
        }
        return data
    }

    private static func literal(_ value: String) throws -> String {
        try String(bytes: JSONEncoder().encode(value), encoding: .utf8) ?? "\"\""
    }

    private struct Envelope: Decodable {
        let data: [String: Repository?]?
    }

    private struct Repository: Decodable {
        let pullRequest: PullRequest?
    }

    private struct Author: Decodable { let login: String }
    private struct QueueEntry: Decodable { let position: Int }
    private struct Commits: Decodable { let nodes: [CommitNode] }
    private struct CommitNode: Decodable { let commit: Commit }
    private struct Commit: Decodable { let statusCheckRollup: CheckRollup? }
    private struct CheckRollup: Decodable { let state: String }

    private struct PullRequest: Decodable {
        let title: String
        let state: String
        let isDraft: Bool
        let updatedAt: Date
        let createdAt: Date
        let mergedAt: Date?
        let reviewDecision: String?
        let mergeQueueEntry: QueueEntry?
        let commits: Commits
        let author: Author?

        var homeState: HomePullRequest.State? {
            if let mergedAt {
                return .merged(mergedAt)
            }
            guard state == "OPEN" else { return nil }
            if reviewDecision == "CHANGES_REQUESTED" {
                return .changesRequested
            }
            if isDraft {
                return .waiting("Draft pull request")
            }
            if let mergeQueueEntry {
                return .waiting("In merge queue · #\(mergeQueueEntry.position)")
            }
            switch commits.nodes.last?.commit.statusCheckRollup?.state {
            case "PENDING", "EXPECTED": return .waiting("Waiting for checks")
            case "ERROR", "FAILURE": return .waiting("Checks failed")
            default: break
            }
            if reviewDecision == "APPROVED" {
                return .waiting("Waiting to merge")
            }
            return .waiting("Waiting for review")
        }

        func model(_ key: PullRequestKey) -> ReviewPullRequest {
            let login = author?.login ?? "Unknown"
            return ReviewPullRequest(
                key: key, title: title, author: Person(id: login, displayName: login, avatarURL: nil),
                isDraft: isDraft, createdAt: createdAt, updatedAt: updatedAt
            )
        }
    }
}
