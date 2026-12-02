import Foundation
import LinUICore

struct AgentSessionInboxDestination: Decodable {
    struct Agent: Decodable {
        var displayName: String
    }

    var issue: LinearAgentSessionIssue?
    var appUser: Agent?

    func apply(to item: inout InboxItem) {
        item.agentName = appUser?.displayName ?? item.agentName
        guard let issue else { return }
        item.issueID = issue.id
        item.issueIdentifier = issue.identifier
        item.title = issue.title
        item.url = issue.url
    }
}

extension LinearAgentSessionClient {
    func inboxDestinations(ids: [String]) async throws -> [String: AgentSessionInboxDestination] {
        var destinations: [String: AgentSessionInboxDestination] = [:]
        for start in stride(from: 0, to: ids.count, by: 25) {
            let batch = ids[start ..< min(start + 25, ids.count)].enumerated()
            let variables = Dictionary(uniqueKeysWithValues: batch
                .map { ("session\($0.offset)", $0.element) })
            let keys = variables.keys.sorted()
            let arguments = keys.map { "$\($0): String!" }.joined(separator: ", ")
            let fields = keys.map { key in
                "\(key): agentSession(id: $\(key)) { issue { id identifier title url } appUser { displayName } }"
            }.joined(separator: "\n")
            let operation = LinearGraphQLOperation(
                operationName: "LinUIInboxAgentSessions",
                query: "query LinUIInboxAgentSessions(\(arguments)) { \(fields) }",
                variables: variables
            )
            let response = try await JSONDecoder().decode(
                InboxAgentSessionResponse.self,
                from: execute(operation)
            )
            for (key, destination) in response.data ?? [:] {
                if let id = variables[key], let destination {
                    destinations[id] = destination
                }
            }
        }
        return destinations
    }
}

private struct InboxAgentSessionResponse: Decodable {
    var data: [String: AgentSessionInboxDestination?]?
}
