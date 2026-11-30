import Foundation
import LinUICore

public enum IssueDetailDecoder {
    public static func decode(_ data: Data) throws -> IssueDetail {
        let envelope: IssueEnvelope
        do {
            envelope = try LinearJSON.makeDecoder().decode(IssueEnvelope.self, from: data)
        } catch let error as LinearDecodingError {
            throw error
        } catch {
            throw LinearDecodingError(
                message: "Could not decode the issue response. \(issueErrorText(error))"
            )
        }
        if envelope.data == nil, let message = envelope.errors?.first?.message, !message.isEmpty {
            throw LinearDecodingError(message: message)
        }
        guard let issue = envelope.data?.issue else {
            throw LinearDecodingError(message: "Response did not include an issue.")
        }
        guard let url = URL(string: issue.url) else {
            throw LinearDecodingError(message: "Issue URL was not valid.")
        }
        return IssueDetail(
            id: issue.id,
            identifier: issue.identifier,
            title: issue.title,
            url: url,
            descriptionText: issue.description ?? "",
            priorityLabel: issue.priorityLabel,
            dueDate: issue.dueDate,
            stateName: issue.state?.name ?? "Unknown",
            stateType: issue.state?.type ?? "unstarted",
            stateColor: issue.state?.color ?? "#8A8F98",
            assignee: issue.assignee.map { actor in
                Person(
                    id: actor.id,
                    displayName: actor.displayName,
                    avatarURL: optionalURL(from: actor.avatarUrl)
                )
            },
            labels: issue.labels?.nodes.map { IssueLabel(name: $0.name, color: $0.color) } ?? [],
            projectName: issue.project?.name,
            teamKey: issue.team?.key ?? "",
            comments: issue.comments?.nodes.map(IssueComment.init(node:)) ?? []
        )
    }
}

private struct IssueEnvelope: Decodable {
    var data: IssueData?
    var errors: [IssueGraphQLError]?
}

private struct IssueData: Decodable {
    var issue: WireIssueDetail?
}

private struct IssueGraphQLError: Decodable {
    var message: String
}

private struct WireIssueDetail: Decodable {
    var id: String
    var identifier: String
    var title: String
    var url: String
    var description: String?
    var priorityLabel: String?
    var dueDate: String?
    var state: WireState?
    var assignee: WirePerson?
    var labels: WireNodes<WireLabel>?
    var project: WireNamed?
    var team: WireTeam?
    var comments: WireNodes<WireIssueComment>?
}

private struct WireState: Decodable {
    var name: String
    var type: String
    var color: String
}

private struct WirePerson: Decodable {
    var id: String
    var displayName: String
    var avatarUrl: String?
}

private struct WireLabel: Decodable {
    var name: String
    var color: String
}

private struct WireNamed: Decodable {
    var name: String
}

private struct WireTeam: Decodable {
    var key: String
}

private struct WireNodes<Node: Decodable>: Decodable {
    var nodes: [Node]
}

private struct WireIssueComment: Decodable {
    var id: String
    var body: String
    var createdAt: Date
    var url: String?
    var parent: WireParent?
    var user: WirePerson?
}

private struct WireParent: Decodable {
    var id: String
}

private extension IssueComment {
    init(node: WireIssueComment) {
        let author = if let user = node.user {
            Person(id: user.id, displayName: user.displayName, avatarURL: optionalURL(from: user.avatarUrl))
        } else {
            Person(id: "linear", displayName: "Linear", avatarURL: nil)
        }
        self.init(
            id: node.id,
            body: node.body,
            createdAt: node.createdAt,
            url: optionalURL(from: node.url),
            parentID: node.parent?.id,
            author: author
        )
    }
}

private func issueErrorText(_ error: Error) -> String {
    let text = String(describing: error)
    if text.count <= 300 {
        return text
    }
    return String(text.prefix(300))
}
