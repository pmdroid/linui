import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Finds the Linear issues that have GitHub pull requests attached.
///
/// Linear's GitHub integration stores each linked pull request as an issue
/// attachment whose `url` is `https://github.com/{owner}/{repo}/pull/{n}`.
/// One `attachments(filter: { url: { in: ... } })` query looks up a whole
/// batch, so a poll costs one Linear request per 50 pull requests instead of
/// one per pull request.
public enum PullRequestLinksQuery {
    public static let document = """
    query PullRequestLinks($urls: [String!]!, $first: Int!) {
      attachments(filter: { url: { in: $urls } }, first: $first) {
        nodes {
          url
          issue {
            id
            identifier
            priority
            priorityLabel
            title
            url
            project { id name color icon }
          }
        }
      }
    }
    """

    /// Pull requests per query.
    public static let batchSize = 50
    /// Attachments per query. Linear's page size limit is 250, which leaves
    /// room for several issues per pull request.
    public static let pageSize = 250

    public static func request(for keys: [PullRequestKey], endpoint: URL = LinearEndpoint.graphql) throws
        -> URLRequest
    {
        let body = Body(
            query: document,
            variables: Variables(urls: keys.map(\.url.absoluteString), first: pageSize)
        )
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private struct Body: Encodable {
        var query: String
        var variables: Variables
    }

    private struct Variables: Encodable {
        var urls: [String]
        var first: Int
    }
}

public enum PullRequestLinksDecoder {
    /// Attachments whose URL is not a GitHub pull request are skipped.
    public static func decode(_ data: Data) throws -> [PullRequestLink] {
        let envelope: LinksEnvelope
        do {
            envelope = try JSONDecoder().decode(LinksEnvelope.self, from: data)
        } catch {
            throw LinearDecodingError(message: "Could not decode the pull request links.")
        }
        if envelope.data == nil, let message = envelope.errors?.first?.message, !message.isEmpty {
            throw LinearDecodingError(message: message)
        }
        guard let nodes = envelope.data?.attachments.nodes else {
            throw LinearDecodingError(message: "Response did not include attachments.")
        }
        return nodes.compactMap { node in
            guard let key = PullRequestKey(urlString: node.url), let issue = node.issue else {
                return nil
            }
            return PullRequestLink(
                key: key,
                issue: LinkedIssue(
                    id: issue.id,
                    identifier: issue.identifier,
                    title: issue.title,
                    url: optionalURL(from: issue.url),
                    projectID: issue.project?.id,
                    projectName: issue.project?.name,
                    projectColor: issue.project?.color,
                    projectIcon: issue.project?.icon,
                    priority: issue.priority,
                    priorityLabel: issue.priorityLabel
                )
            )
        }
    }
}

/// `PullRequestLinking` over Linear's GraphQL API.
///
/// `transport` adds the Linear token; the app passes `AuthorizedTransport`.
/// Non-2xx answers throw, and the Reviews bucket keeps the links from the
/// last successful lookup.
public struct LinearPullRequestLinker: PullRequestLinking {
    private let transport: any HTTPTransport
    private let endpoint: URL

    public init(transport: any HTTPTransport, endpoint: URL = LinearEndpoint.graphql) {
        self.transport = transport
        self.endpoint = endpoint
    }

    public func links(for keys: [PullRequestKey]) async throws -> [PullRequestLink] {
        var links: [PullRequestLink] = []
        var start = keys.startIndex
        while start < keys.endIndex {
            let end = min(start + PullRequestLinksQuery.batchSize, keys.endIndex)
            let request = try PullRequestLinksQuery.request(
                for: Array(keys[start ..< end]),
                endpoint: endpoint
            )
            let (data, response) = try await transport.send(request)
            guard (200 ..< 300).contains(response.statusCode) else {
                throw LinearDecodingError(
                    message: "Linear answered \(response.statusCode) to the links query."
                )
            }
            links += try PullRequestLinksDecoder.decode(data)
            start = end
        }
        return links
    }
}

private struct LinksEnvelope: Decodable {
    var data: LinksData?
    var errors: [LinksError]?
}

private struct LinksData: Decodable {
    var attachments: LinksConnection
}

private struct LinksConnection: Decodable {
    var nodes: [LinksNode]
}

private struct LinksNode: Decodable {
    var url: String
    var issue: LinksIssue?
}

private struct LinksIssue: Decodable {
    var id: String
    var identifier: String
    var title: String
    var url: String?
    var project: LinksProject?
    var priority: Int?
    var priorityLabel: String?
}

private struct LinksProject: Decodable {
    var id: String
    var name: String
    var color: String?
    var icon: String?
}

private struct LinksError: Decodable {
    var message: String
}
