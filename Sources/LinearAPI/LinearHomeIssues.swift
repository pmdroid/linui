import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct LinearHomeIssues: Sendable {
    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport) {
        self.transport = transport
    }

    static let query = """
    query HomeIssues($filter: IssueFilter!, $after: String) {
      issues(first: 25, after: $after, filter: $filter) {
        nodes {
          id identifier title url updatedAt
          assignee { id }
          project { id name }
          team { id name }
          state { name type }
          inverseRelations(first: 20) { nodes { type issue { identifier state { type } } } }
          attachments(first: 20) { nodes { url } }
        }
        pageInfo { hasNextPage endCursor }
      }
    }
    """

    public func fetch(
        viewerID: String,
        delegatedIDs: Set<String>,
        linkedIDs: Set<String>
    ) async throws -> [HomeIssue] {
        let state = ["type": ["in": ["unstarted", "started"]]]
        var filters: [[String: Any]] = [["assignee": ["id": ["eq": viewerID]], "state": state]]
        let relatedIDs = delegatedIDs.union(linkedIDs)
        if !relatedIDs.isEmpty {
            filters.append(["id": ["in": relatedIDs.sorted()]])
        }
        var cursor: String?
        var visited = Set<String>()
        var issues: [HomeIssue] = []
        repeat {
            try Task.checkCancellation()
            var variables: [String: Any] = ["filter": ["or": filters]]
            variables["after"] = cursor
            var request = URLRequest(url: LinearEndpoint.graphql)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "query": Self.query,
                "variables": variables,
            ])
            let (data, response) = try await transport.send(request)
            let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, field in
                result[String(describing: field.key)] = String(describing: field.value)
            }
            if let error = LinearClientError.forHTTPResponse(
                statusCode: response.statusCode, body: data, headers: headers
            ) {
                throw error
            }
            let page = try JSONDecoder().decode(Envelope.self, from: data).data.issues
            issues += page.nodes.map { node in
                node.model(isOwned: node.assignee?.id == viewerID || delegatedIDs.contains(node.id))
            }
            cursor = page.pageInfo.hasNextPage ? page.pageInfo.endCursor : nil
        } while cursor.map({ visited.insert($0).inserted }) == true
        return issues
    }

    private struct Envelope: Decodable {
        let data: Payload
    }

    private struct Payload: Decodable {
        let issues: Page
    }

    private struct Page: Decodable {
        let nodes: [Node]
        let pageInfo: PageInfo
    }

    private struct PageInfo: Decodable {
        let hasNextPage: Bool
        let endCursor: String?
    }

    private struct Connection<Element: Decodable>: Decodable {
        let nodes: [Element]
    }

    private struct Reference: Decodable {
        let id: String
        let name: String
    }

    private struct Assignee: Decodable {
        let id: String
    }

    private struct Status: Decodable {
        let type: String
        let name: String?
    }

    private struct Blocker: Decodable {
        let identifier: String
        let state: Status
    }

    private struct Relation: Decodable {
        let type: String
        let issue: Blocker
    }

    private struct Attachment: Decodable {
        let url: String
    }

    private struct Node: Decodable {
        let id: String
        let identifier: String
        let title: String
        let url: URL?
        let updatedAt: String
        let assignee: Assignee?
        let project: Reference?
        let team: Reference?
        let state: Status
        let inverseRelations: Connection<Relation>
        let attachments: Connection<Attachment>

        func model(isOwned: Bool) -> HomeIssue {
            HomeIssue(
                issue: LinkedIssue(
                    id: id,
                    identifier: identifier,
                    title: title,
                    url: url,
                    projectID: project?.id,
                    projectName: project?.name
                ),
                team: team.map { InboxRuleReference(id: $0.id, name: $0.name) },
                updatedAt: LinearDate.parse(updatedAt) ?? .distantPast,
                state: state.name ?? "Queued",
                isOwned: isOwned,
                isQueued: state.type == "unstarted",
                blockers: inverseRelations.nodes.compactMap {
                    guard ["started", "unstarted"].contains(state.type),
                          $0.type == "blocks",
                          !["completed", "canceled", "duplicate"].contains($0.issue.state.type)
                    else { return nil }
                    return $0.issue.identifier
                },
                pullRequests: attachments.nodes.compactMap { PullRequestKey(urlString: $0.url) }
            )
        }
    }
}
