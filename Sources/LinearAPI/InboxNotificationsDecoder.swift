import Foundation
import LinUICore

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

    /// The node keys the decoder reads. Debug exports list any other key
    /// Linear sent as dropped.
    public static var nodeKeys: Set<String> {
        Set(InboxNode.CodingKeys.allCases.map(\.rawValue))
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

/// One `Notification`. Fields from inline fragments arrive flat in the node,
/// so every fragment's fields are optional here.
private struct InboxNode: Decodable {
    var typename: String?
    var id: String
    var type: String
    var category: String?
    var readAt: Date?
    var snoozedUntilAt: Date?
    var createdAt: Date
    var updatedAt: Date?
    var actor: WireActor?
    var botActor: WireBotActor?
    var reactionEmoji: String?
    var comment: WireComment?
    var parentComment: WireParentComment?
    var issue: WireIssue?
    var project: WireProject?
    var projectUpdate: WireProjectUpdate?
    var pullRequestId: String?
    var agentSessionId: String?
    var documentId: String?
    var initiative: WireInitiative?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case typename = "__typename"
        case id
        case type
        case category
        case readAt
        case snoozedUntilAt
        case createdAt
        case updatedAt
        case actor
        case botActor
        case reactionEmoji
        case comment
        case parentComment
        case issue
        case project
        case projectUpdate
        case pullRequestId
        case agentSessionId
        case documentId
        case initiative
    }
}

private struct WireActor: Decodable {
    var id: String
    var displayName: String
    var avatarUrl: String?
}

/// An integration (GitHub, for example) that sent the notification instead of a user.
private struct WireBotActor: Decodable {
    var id: String?
    var name: String?
    var avatarUrl: String?
}

private struct WireInitiative: Decodable {
    var id: String
    var name: String
}

private struct WireInboxSession: Decodable {
    struct Agent: Decodable {
        var displayName: String
    }

    var id: String
    var appUser: Agent?
}

private struct WireComment: Decodable {
    var agentSession: WireInboxSession?
    var id: String?
    var body: String
    var createdAt: Date?
    var url: String?
    var user: WireActor?
    var parent: WireParentComment?
}

/// A comment's parent. Linear sends it as `parentComment` on the notification
/// or as `comment.parent`; it carries no parent of its own. The inbox query may
/// ask only for its `id` (to route replies), so every field is optional.
private struct WireParentComment: Decodable {
    var agentSession: WireInboxSession?
    var id: String?
    var body: String?
    var createdAt: Date?
    var url: String?
    var user: WireActor?
}

private struct WireIssue: Decodable {
    var id: String
    var identifier: String
    var title: String
    var url: String?
    var project: WireProject?
    var team: WireTeam?
    var labels: WireLabelConnection?
    var priority: Int?
    var priorityLabel: String?
}

private struct WireTeam: Decodable {
    var id: String?
    var key: String?
    var name: String?
}

private struct WireLabelConnection: Decodable {
    var nodes: [WireLabel]
}

private struct WireLabel: Decodable {
    var name: String
    var color: String?
}

private struct WireProject: Decodable {
    var id: String
    var name: String
    var url: String?
    var color: String?
    var icon: String?
}

private struct WireProjectUpdate: Decodable {
    var body: String
    var createdAt: Date?
    var url: String?
    var user: WireActor?
}

extension InboxItem {
    fileprivate init(node: InboxNode) {
        let session = node.comment?.agentSession ?? node.comment?.parent?.agentSession
            ?? node.parentComment?.agentSession
        let project = node.issue?.project ?? node.project
        let category = InboxCategory.resolve(
            typename: node.typename,
            pullRequestID: node.pullRequestId,
            hasIssue: node.issue != nil,
            hasProject: project != nil
        )
        self.init(
            id: node.id,
            type: node.type,
            category: category,
            notificationCategory: node.category,
            readAt: node.readAt,
            snoozedUntilAt: node.snoozedUntilAt,
            createdAt: node.createdAt,
            updatedAt: node.updatedAt,
            actor: Self.actor(for: node),
            title: Self.title(for: node),
            message: Self.message(for: node),
            issueID: node.issue?.id,
            issueIdentifier: node.issue?.identifier,
            priority: node.issue?.priority,
            priorityLabel: node.issue?.priorityLabel,
            projectID: project?.id,
            projectName: project?.name,
            projectColor: project?.color,
            projectIcon: project?.icon,
            pullRequestID: node.pullRequestId,
            commentID: node.comment?.id,
            commentParentID: node.comment?.parent?.id ?? node.parentComment?.id,
            url: Self.url(for: node),
            teamID: node.issue?.team?.id,
            teamKey: node.issue?.team?.key,
            teamName: node.issue?.team?.name,
            issueLabels: node.issue?.labels.map { connection in
                connection.nodes.map { IssueLabel(name: $0.name, color: $0.color ?? "#8A8F98") }
            },
            actorIsBot: node.actor == nil && node.botActor != nil,
            agentSessionID: node.agentSessionId ?? session?.id,
            agentName: session?.appUser?.displayName
        )
    }

    private static func actor(for node: InboxNode) -> Person {
        if let actor = node.actor {
            return Person(actor: actor)
        }
        if let bot = node.botActor, let name = bot.name, !name.isEmpty {
            return Person(id: bot.id ?? name, displayName: name, avatarURL: optionalURL(from: bot.avatarUrl))
        }
        return InboxPlaceholder.actor
    }

    private static func message(for node: InboxNode) -> NotificationMessage {
        // Shown only when Linear sent its text; an id-only parent still marks a reply.
        let parent = [node.parentComment, node.comment?.parent].lazy.compactMap(\.self)
            .first { $0.body != nil }
        let emoji = node.reactionEmoji?.trimmingCharacters(in: .whitespacesAndNewlines)
        return NotificationMessage(
            comment: node.comment.map { comment in
                MessageBody(
                    author: comment.user.map(Person.init(actor:)),
                    body: comment.body,
                    createdAt: comment.createdAt,
                    url: optionalURL(from: comment.url)
                )
            },
            parentComment: parent.map { comment in
                MessageBody(
                    author: comment.user.map(Person.init(actor:)),
                    body: comment.body ?? "",
                    createdAt: comment.createdAt,
                    url: optionalURL(from: comment.url)
                )
            },
            projectUpdate: node.projectUpdate.map { update in
                MessageBody(
                    author: update.user.map(Person.init(actor:)),
                    body: update.body,
                    createdAt: update.createdAt,
                    url: optionalURL(from: update.url)
                )
            },
            reactionEmoji: emoji?.isEmpty == false ? emoji : nil
        )
    }

    /// The most specific Linear page for the notification.
    private static func url(for node: InboxNode) -> URL? {
        let candidates = [
            node.comment?.url,
            node.projectUpdate?.url,
            node.issue?.url,
            node.project?.url,
        ]
        return candidates.lazy.compactMap(optionalURL(from:)).first
    }

    private static func title(for node: InboxNode) -> String {
        if let title = node.issue?.title, !title.isEmpty {
            return title
        }
        if let body = node.projectUpdate?.body, !body.isEmpty {
            return firstLine(body)
        }
        if node.pullRequestId != nil {
            return InboxPlaceholder.pullRequestTitle
        }
        if let name = node.project?.name, !name.isEmpty {
            return name
        }
        if let name = node.initiative?.name, !name.isEmpty {
            return name
        }
        if node.documentId != nil {
            return InboxPlaceholder.documentTitle
        }
        return node.type
    }
}

private extension InboxCategory {
    /// `__typename` decides. Linear's `category` is the notification reason
    /// (`mentions`, `reviews`, ...), not the subject, so it is not used here.
    /// The payload is only a fallback for a response without `__typename`.
    static func resolve(
        typename: String?,
        pullRequestID: String?,
        hasIssue: Bool,
        hasProject: Bool
    ) -> InboxCategory {
        if let typename, !typename.isEmpty {
            return InboxCategory(typename: typename)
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
