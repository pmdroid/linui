import Foundation
import LinUICore

public struct InboxPage: Equatable, Sendable {
    public var items: [InboxItem]
    public var hasNextPage: Bool
    public var endCursor: String?

    public init(items: [InboxItem], hasNextPage: Bool, endCursor: String?) {
        self.items = items
        self.hasNextPage = hasNextPage
        self.endCursor = endCursor
    }
}

public enum InboxNotificationsDecoder {
    public static func decode(_ data: Data) throws -> InboxPage {
        let envelope: InboxEnvelope
        do {
            envelope = try LinearJSON.makeDecoder().decode(InboxEnvelope.self, from: data)
        } catch let error as LinearDecodingError {
            throw error
        } catch {
            throw LinearDecodingError(message: "Could not decode the inbox response. \(trimmed(error))")
        }
        if envelope.data == nil, let message = envelope.errors?.first?.message, !message.isEmpty {
            throw LinearDecodingError(message: message)
        }
        guard let connection = envelope.data?.inboxNotifications else {
            throw LinearDecodingError(message: "Response did not include inboxNotifications.")
        }
        return InboxPage(
            items: connection.nodes.map(InboxItem.init(node:)),
            hasNextPage: connection.pageInfo.hasNextPage,
            endCursor: connection.pageInfo.endCursor
        )
    }
}

private struct InboxEnvelope: Decodable {
    var data: InboxData?
    var errors: [GraphQLError]?
}

private struct InboxData: Decodable {
    var inboxNotifications: InboxConnection
}

private struct InboxConnection: Decodable {
    var pageInfo: PageInfo
    var nodes: [InboxNode]
}

private struct PageInfo: Decodable {
    var hasNextPage: Bool
    var endCursor: String?
}

private struct GraphQLError: Decodable {
    var message: String
}

private struct InboxNode: Decodable {
    var id: String
    var type: String
    var category: String?
    var readAt: Date?
    var snoozedUntilAt: Date?
    var createdAt: Date
    var actor: WireActor?
    var comment: WireComment?
    var issue: WireIssue?
    var project: WireProject?
    var projectUpdate: WireProjectUpdate?
    var pullRequestId: String?
}

private struct WireActor: Decodable {
    var id: String
    var displayName: String
    var avatarUrl: String?
}

private struct WireComment: Decodable {
    var id: String?
    var body: String
    var parent: WireCommentParent?
}

private struct WireCommentParent: Decodable {
    var id: String
}

private struct WireIssue: Decodable {
    var id: String
    var identifier: String
    var title: String
    var project: WireProject?
}

private struct WireProject: Decodable {
    var id: String
    var name: String
}

private struct WireProjectUpdate: Decodable {
    var body: String
}

extension InboxItem {
    fileprivate init(node: InboxNode) {
        let project = node.issue?.project ?? node.project
        let category = InboxCategory.resolve(
            named: node.category,
            pullRequestID: node.pullRequestId,
            hasIssue: node.issue != nil,
            hasProject: project != nil
        )
        self.init(
            id: node.id,
            type: node.type,
            category: category,
            readAt: node.readAt,
            snoozedUntilAt: node.snoozedUntilAt,
            createdAt: node.createdAt,
            actor: node.actor.map(Person.init(actor:)) ?? Person(
                id: "linear",
                displayName: "Linear",
                avatarURL: nil
            ),
            title: Self.title(for: node),
            snippet: node.comment?.body ?? node.projectUpdate?.body ?? "",
            issueID: node.issue?.id,
            issueIdentifier: node.issue?.identifier,
            projectID: project?.id,
            projectName: project?.name,
            pullRequestID: node.pullRequestId,
            commentID: node.comment?.id,
            commentParentID: node.comment?.parent?.id
        )
    }

    private static func title(for node: InboxNode) -> String {
        if let title = node.issue?.title, !title.isEmpty {
            return title
        }
        if let body = node.projectUpdate?.body, !body.isEmpty {
            return firstLine(body)
        }
        if node.pullRequestId != nil {
            return "Pull request"
        }
        if let name = node.project?.name, !name.isEmpty {
            return name
        }
        return node.type
    }
}

private extension InboxCategory {
    static func resolve(
        named raw: String?,
        pullRequestID: String?,
        hasIssue: Bool,
        hasProject: Bool
    ) -> InboxCategory {
        if let raw, let known = InboxCategory(rawValue: raw), known != .unknown {
            return known
        }
        if pullRequestID != nil {
            return .pullRequest
        }
        if hasIssue {
            return .issue
        }
        if hasProject {
            return .project
        }
        return .unknown
    }
}

private extension Person {
    init(actor: WireActor) {
        self.init(id: actor.id, displayName: actor.displayName, avatarURL: optionalURL(from: actor.avatarUrl))
    }
}

private func firstLine(_ body: String) -> String {
    body.split(whereSeparator: \.isNewline).first.map(String.init) ?? body
}

private func trimmed(_ error: Error) -> String {
    let text = String(describing: error)
    if text.count <= 300 {
        return text
    }
    return String(text.prefix(300))
}
