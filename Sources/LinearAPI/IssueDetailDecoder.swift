import Foundation
import LinUICore

/// Cursor state of a comments connection.
public struct CommentPageInfo: Equatable, Sendable {
    public var hasNextPage: Bool
    public var endCursor: String?

    public init(hasNextPage: Bool, endCursor: String?) {
        self.hasNextPage = hasNextPage
        self.endCursor = endCursor
    }

    public static let complete = CommentPageInfo(hasNextPage: false, endCursor: nil)
}

/// An `IssueDetail` response: the issue with its first comment page.
public struct IssueDetailResponse: Equatable, Sendable {
    public var detail: IssueDetail
    public var comments: CommentPageInfo

    public init(detail: IssueDetail, comments: CommentPageInfo) {
        self.detail = detail
        self.comments = comments
    }
}

/// An `IssueComments` response: one more page of an issue's comments.
public struct IssueCommentsPage: Equatable, Sendable {
    public var comments: [IssueComment]
    public var pageInfo: CommentPageInfo

    public init(comments: [IssueComment], pageInfo: CommentPageInfo) {
        self.comments = comments
        self.pageInfo = pageInfo
    }
}

public enum IssueDetailDecoder {
    public static func decode(_ data: Data) throws -> IssueDetail {
        try decodeResponse(data).detail
    }

    public static func decodeResponse(_ data: Data) throws -> IssueDetailResponse {
        let issue = try decodeIssue(WireIssueDetail.self, from: data, what: "issue")
        guard let url = URL(string: issue.url), url.scheme != nil else {
            throw LinearDecodingError(message: "Issue URL was not valid.")
        }
        let relations = (issue.relations?.nodes ?? []).compactMap { node in
            node.relatedIssue.map { IssueRelation(wire: node, issue: $0, direction: .outgoing) }
        } + (issue.inverseRelations?.nodes ?? []).compactMap { node in
            node.issue.map { IssueRelation(wire: node, issue: $0, direction: .inverse) }
        }
        let detail = IssueDetail(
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
            assignee: issue.assignee.map(Person.init(wire:)),
            labels: issue.labels?.nodes.map { IssueLabel(name: $0.name, color: $0.color) } ?? [],
            projectName: issue.project?.name,
            teamKey: issue.team?.key ?? "",
            comments: issue.comments?.nodes.map(IssueComment.init(node:)) ?? [],
            priority: Int((issue.priority ?? 0).rounded()),
            cycle: issue.cycle.map(IssueCycle.init(wire:)),
            branchName: issue.branchName ?? "",
            updatedAt: issue.updatedAt,
            relations: relations,
            attachments: (issue.attachments?.nodes ?? []).compactMap(IssueAttachment.init(wire:)),
            delegate: issue.delegate.map {
                Person(
                    id: $0.id,
                    displayName: $0.name ?? $0.displayName,
                    avatarURL: optionalURL(from: $0.avatarUrl)
                )
            }
        )
        return IssueDetailResponse(detail: detail, comments: issue.comments?.pageInfo?.model ?? .complete)
    }
}

public enum IssueCommentsPageDecoder {
    public static func decode(_ data: Data) throws -> IssueCommentsPage {
        let issue = try decodeIssue(WireIssueComments.self, from: data, what: "comments")
        guard let connection = issue.comments else {
            throw LinearDecodingError(message: "Response did not include comments.")
        }
        return IssueCommentsPage(
            comments: connection.nodes.map(IssueComment.init(node:)),
            pageInfo: connection.pageInfo?.model ?? .complete
        )
    }
}

private func decodeIssue<Issue: Decodable>(_: Issue.Type, from data: Data, what: String) throws -> Issue {
    let envelope: IssueEnvelope<Issue>
    do {
        envelope = try LinearJSON.makeDecoder().decode(IssueEnvelope<Issue>.self, from: data)
    } catch {
        throw LinearDecodingError(message: "Could not decode the \(what) response. \(issueErrorText(error))")
    }
    guard let issue = envelope.data?.issue else {
        if let message = envelope.errors?.first?.message, !message.isEmpty {
            throw LinearDecodingError(message: message)
        }
        throw LinearDecodingError(message: "Response did not include an issue.")
    }
    return issue
}

private struct IssueEnvelope<Issue: Decodable>: Decodable {
    var data: IssueData<Issue>?
    var errors: [IssueGraphQLError]?
}

private struct IssueData<Issue: Decodable>: Decodable {
    var issue: Issue?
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
    var priority: Double?
    var priorityLabel: String?
    var dueDate: String?
    var branchName: String?
    var updatedAt: Date?
    var state: WireState?
    var assignee: WirePerson?
    var delegate: WirePerson?
    var labels: WireNodes<WireLabel>?
    var project: WireNamed?
    var cycle: WireCycle?
    var team: WireTeam?
    var comments: WireCommentConnection?
    var relations: WireNodes<WireRelation>?
    var inverseRelations: WireNodes<WireRelation>?
    var attachments: WireNodes<WireAttachment>?
}

private struct WireIssueComments: Decodable {
    var comments: WireCommentConnection?
}

private struct WireState: Decodable {
    var name: String
    var type: String
    var color: String
}

struct WirePerson: Decodable {
    var id: String
    var name: String?
    var displayName: String
    var avatarUrl: String?
}

struct WireBot: Decodable {
    var id: String?
    var name: String?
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

private struct WireCycle: Decodable {
    var id: String
    var number: Double
    var name: String?
    var startsAt: Date?
    var endsAt: Date?
}

private struct WireNodes<Node: Decodable>: Decodable {
    var nodes: [Node]
}

private struct WirePageInfo: Decodable {
    var hasNextPage: Bool
    var endCursor: String?

    var model: CommentPageInfo {
        CommentPageInfo(hasNextPage: hasNextPage, endCursor: endCursor)
    }
}

private struct WireCommentConnection: Decodable {
    var pageInfo: WirePageInfo?
    var nodes: [WireIssueComment]
}

/// A comment as `IssueDetailQuery` and `LinearCommentClient` select it.
struct WireIssueComment: Decodable {
    var id: String
    var body: String
    var createdAt: Date
    var editedAt: Date?
    var url: String?
    var parentId: String?
    var agentSession: WireParent?
    var parent: WireParent?
    var resolvedAt: Date?
    var user: WirePerson?
    var botActor: WireBot?
    var externalUser: WirePerson?
    var resolvingUser: WirePerson?
}

struct WireParent: Decodable {
    var id: String
    var agentSession: WireSessionID?
}

struct WireSessionID: Decodable {
    var id: String
}

private struct WireRelation: Decodable {
    var id: String
    var type: String
    var relatedIssue: WireRelatedIssue?
    var issue: WireRelatedIssue?
}

private struct WireRelatedIssue: Decodable {
    var id: String
    var identifier: String
    var title: String
    var url: String?
    var state: WireState?
}

private struct WireAttachment: Decodable {
    var id: String
    var title: String
    var subtitle: String?
    var url: String
    var sourceType: String?
    var metadata: WireAttachmentMetadata?
    var createdAt: Date?
}

/// Reads the few `metadata` keys LinUI uses and ignores everything else,
/// including values of an unexpected type.
private struct WireAttachmentMetadata: Decodable {
    var model = IssueAttachment.Metadata()

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? {
            nil
        }

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue _: Int) {
            nil
        }
    }

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: Key.self) else {
            return
        }
        func string(_ key: String) -> String? {
            let value = try? container.decodeIfPresent(String.self, forKey: Key(stringValue: key))
            return value?.isEmpty == false ? value : nil
        }
        let numberKey = Key(stringValue: "number")
        let number = (try? container.decodeIfPresent(Int.self, forKey: numberKey))
            ?? (try? container.decodeIfPresent(Double.self, forKey: numberKey)).flatMap { Int(exactly: $0) }
            ?? string("number").flatMap { Int($0) }
        let ownerRepo = string("repoLogin").flatMap { login in string("repoName").map { "\(login)/\($0)" } }
        model = IssueAttachment.Metadata(
            number: number,
            status: string("status"),
            draft: try? container.decodeIfPresent(Bool.self, forKey: Key(stringValue: "draft")),
            repository: string("repo") ?? ownerRepo,
            branch: string("branch"),
            targetBranch: string("targetBranch"),
            reviewDecision: string("reviewDecision")
        )
    }
}

private extension Person {
    init(wire: WirePerson) {
        self.init(id: wire.id, displayName: wire.displayName, avatarURL: optionalURL(from: wire.avatarUrl))
    }

    init?(bot: WireBot?) {
        guard let bot else {
            return nil
        }
        let name = bot.name?.isEmpty == false ? bot.name ?? "Bot" : "Bot"
        self.init(id: bot.id ?? "bot-\(name)", displayName: name, avatarURL: optionalURL(from: bot.avatarUrl))
    }
}

extension IssueComment {
    init(node: WireIssueComment) {
        let author = node.user.map(Person.init(wire:))
            ?? Person(bot: node.botActor)
            ?? node.externalUser.map(Person.init(wire:))
            ?? Person(id: "linear", displayName: "Linear", avatarURL: nil)
        self.init(
            id: node.id,
            body: node.body,
            createdAt: node.createdAt,
            url: optionalURL(from: node.url),
            parentID: node.parentId ?? node.parent?.id,
            author: author,
            editedAt: node.editedAt,
            resolvedAt: node.resolvedAt,
            resolvedBy: node.resolvingUser.map(Person.init(wire:)),
            agentSessionID: node.agentSession?.id ?? node.parent?.agentSession?.id
        )
    }
}

private extension IssueCycle {
    init(wire: WireCycle) {
        self.init(
            id: wire.id,
            number: Int(wire.number.rounded()),
            name: wire.name,
            startsAt: wire.startsAt,
            endsAt: wire.endsAt
        )
    }
}

private extension IssueRelation {
    init(wire: WireRelation, issue: WireRelatedIssue, direction: Direction) {
        self.init(
            id: wire.id,
            type: wire.type,
            direction: direction,
            issue: RelatedIssue(
                id: issue.id,
                identifier: issue.identifier,
                title: issue.title,
                url: optionalURL(from: issue.url),
                stateName: issue.state?.name ?? "Unknown",
                stateType: issue.state?.type ?? "unstarted",
                stateColor: issue.state?.color ?? "#8A8F98"
            )
        )
    }
}

private extension IssueAttachment {
    /// Attachments without a usable URL are dropped; there is nothing to open.
    init?(wire: WireAttachment) {
        guard let url = optionalURL(from: wire.url) else {
            return nil
        }
        self.init(
            id: wire.id,
            title: wire.title,
            subtitle: wire.subtitle,
            url: url,
            sourceType: wire.sourceType,
            createdAt: wire.createdAt,
            metadata: wire.metadata?.model ?? IssueAttachment.Metadata()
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
