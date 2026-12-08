import Foundation
import LinUICore

/// Reads `LinearAgentSessionQuery` responses.
enum LinearAgentSessionDecoder {
    /// The newest sessions from the `head` and `tail` pages, at most `limit`.
    static func sessions(from data: Data, limit: Int) throws -> [LinearAgentSession] {
        let pages = try pages(from: data)
        return LinearAgentSessionList.merged(
            fresh: (pages.head?.sessions ?? []) + (pages.tail?.sessions ?? []),
            limit: limit
        )
    }

    static func pages(from data: Data) throws -> SessionsData {
        let envelope = try decode(SessionsEnvelope.self, from: data, what: "agentSessions")
        guard let payload = envelope.data, payload.head != nil else {
            throw LinearDecodingError(message: envelope
                .firstError ?? "Response did not include agentSessions.")
        }
        return payload
    }

    static func session(from data: Data) throws -> LinearAgentSessionDetail {
        let envelope = try decode(SessionEnvelope.self, from: data, what: "agentSession")
        guard let node = envelope.data?.agentSession else {
            throw LinearDecodingError(message: envelope
                .firstError ?? "Response did not include agentSession.")
        }
        var seen = Set<String>()
        let activities = ((node.head?.nodes ?? []) + (node.tail?.nodes ?? []))
            .filter { seen.insert($0.id).inserted }
            .map(\.model)
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        let session = node.session.model
        return LinearAgentSessionDetail(
            session: session,
            activities: activities,
            threadMessages: node.thread?.messages(agentID: session.agent.id) ?? []
        )
    }

    private static func decode<T: Decodable>(_: T.Type, from data: Data, what: String) throws -> T {
        do {
            return try LinearJSON.makeDecoder().decode(T.self, from: data)
        } catch {
            throw LinearDecodingError(
                message: GraphQLErrorBody.firstMessage(in: data) ?? "Could not read the \(what) response: \(error)"
            )
        }
    }
}

// MARK: Wire types

private struct GraphQLMessage: Decodable {
    var message: String
}

private struct SessionsEnvelope: Decodable {
    var data: SessionsData?
    var errors: [GraphQLMessage]?

    var firstError: String? {
        errors?.first?.message
    }
}

struct SessionsData: Decodable {
    var head: SessionConnection?
    var tail: SessionConnection?
}

struct SessionConnection: Decodable {
    fileprivate var nodes: [WireAgentSession]
    var pageInfo: SessionPageInfo?

    var sessions: [LinearAgentSession] {
        nodes.map(\.model)
    }
}

struct SessionPageInfo: Decodable {
    var startCursor: String?
    var endCursor: String?
    var hasNextPage: Bool
    var hasPreviousPage: Bool
}

private struct SessionEnvelope: Decodable {
    var data: SessionData?
    var errors: [GraphQLMessage]?

    var firstError: String? {
        errors?.first?.message
    }
}

private struct SessionData: Decodable {
    var agentSession: WireAgentSessionDetail?
}

/// The session's own fields plus its two activity pages.
private struct WireAgentSessionDetail: Decodable {
    var session: WireAgentSession
    var head: ActivityConnection?
    var tail: ActivityConnection?
    var thread: WireThread?

    private enum CodingKeys: String, CodingKey {
        case head
        case tail
        case thread
    }

    init(from decoder: any Decoder) throws {
        session = try WireAgentSession(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        head = try container.decodeIfPresent(ActivityConnection.self, forKey: .head)
        tail = try container.decodeIfPresent(ActivityConnection.self, forKey: .tail)
        thread = try container.decodeIfPresent(WireThread.self, forKey: .thread)
    }
}

private struct WireThread: Decodable {
    struct Replies: Decodable {
        var nodes: [WireThreadComment]
    }

    var children: Replies?
    var parent: Parent?

    struct Parent: Decodable {
        var children: Replies?
    }

    func messages(agentID: String) -> [LinearAgentActivity] {
        let comments = parent == nil ? children?.nodes : parent?.children?.nodes
        return (comments ?? []).map { $0.message(agentID: agentID) }
    }
}

private struct WireThreadComment: Decodable {
    var id: String
    var body: String
    var createdAt: Date
    var user: WireUser?

    func message(agentID: String) -> LinearAgentActivity {
        let isAgent = user?.id == agentID
        return LinearAgentActivity(
            id: id,
            createdAt: createdAt,
            content: isAgent ? .response(body) : .prompt(body),
            author: user?.person(preferName: isAgent),
            sourceCommentID: id
        )
    }
}

private struct ActivityConnection: Decodable {
    var nodes: [WireAgentActivity]
}

private struct WireUser: Decodable {
    var id: String
    var name: String?
    var displayName: String?
    var avatarUrl: String?

    /// Agents go by their app name ("Paws"); people by their display name,
    /// as in comments.
    func person(preferName: Bool) -> Person {
        let preferred = preferName ? name : displayName
        let fallback = preferName ? displayName : name
        let shown = [preferred, fallback].compactMap(\.self).first { !$0.isEmpty } ?? "Unknown"
        return Person(id: id, displayName: shown, avatarURL: optionalURL(from: avatarUrl))
    }
}

private struct WireIssue: Decodable {
    var id: String
    var identifier: String
    var title: String
    var url: String?
    var project: LinearAgentSessionProject?
}

private struct WireComment: Decodable {
    struct Parent: Decodable {
        var id: String
    }

    var id: String
    var parent: Parent?
}

private struct WireLink: Decodable {
    var label: String?
    var url: String
}

private struct WireAgentSession: Decodable {
    var id: String
    var status: String
    var url: String?
    var summary: String?
    var plan: WirePlan?
    var createdAt: Date
    var updatedAt: Date
    var startedAt: Date?
    var endedAt: Date?
    var dismissedAt: Date?
    var appUser: WireUser?
    var creator: WireUser?
    var issue: WireIssue?
    var comment: WireComment?
    var externalLinks: [WireLink]?
    var activityHead: ActivityConnection?
    var activityTail: ActivityConnection?

    var latestActivity: String? {
        ((activityHead?.nodes ?? []) + (activityTail?.nodes ?? []))
            .map(\.model)
            .max { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }?.preview
    }

    var model: LinearAgentSession {
        let agent = appUser?.person(preferName: true)
            ?? Person(id: "agent", displayName: "Agent", avatarURL: nil)
        return LinearAgentSession(
            id: id,
            // A status newer than this build reads as stale: shown, never
            // counted as running.
            status: LinearAgentSessionStatus(rawValue: status) ?? .stale,
            agent: agent,
            creator: creator?.person(preferName: false),
            issue: issue.map {
                LinearAgentSessionIssue(
                    id: $0.id,
                    identifier: $0.identifier,
                    title: $0.title,
                    url: optionalURL(from: $0.url),
                    project: $0.project
                )
            },
            // Replies nest one level: answer the thread's top-level comment.
            threadCommentID: comment.map { $0.parent?.id ?? $0.id },
            url: optionalURL(from: url),
            externalLinks: (externalLinks ?? []).compactMap { link in
                optionalURL(from: link.url).map { LinearAgentSessionLink(label: link.label ?? "", url: $0) }
            },
            plan: plan?.steps ?? [],
            summary: summary.flatMap { $0.isEmpty ? nil : $0 },
            latestActivity: latestActivity,
            createdAt: createdAt,
            updatedAt: updatedAt,
            startedAt: startedAt,
            endedAt: endedAt,
            dismissedAt: dismissedAt
        )
    }
}

/// `AgentSession.plan` is a JSON scalar. Agents send an array of
/// `{content, status}` steps; an object with `entries` (or `steps`) is read
/// too, and so is either one encoded as a JSON string (finear sends that).
private struct WirePlan: Decodable {
    struct Step: Decodable {
        var content: String?
        var status: String?
    }

    var steps: [LinearAgentPlanStep]

    private struct Wrapped: Decodable {
        var entries: [Step]?
        var steps: [Step]?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw: [Step] = if let list = try? container.decode([Step].self) {
            list
        } else if let wrapped = try? container.decode(Wrapped.self) {
            wrapped.entries ?? wrapped.steps ?? []
        } else if let text = try? container.decode(String.self) {
            Self.decodeSteps(Data(text.utf8))
        } else {
            []
        }
        steps = Self.model(raw)
    }

    private static func decodeSteps(_ data: Data) -> [Step] {
        if let list = try? JSONDecoder().decode([Step].self, from: data) {
            return list
        }
        let wrapped = try? JSONDecoder().decode(Wrapped.self, from: data)
        return wrapped?.entries ?? wrapped?.steps ?? []
    }

    private static func model(_ raw: [Step]) -> [LinearAgentPlanStep] {
        raw.compactMap { step in
            guard let content = step.content?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !content.isEmpty
            else {
                return nil
            }
            let status = step.status.flatMap(LinearAgentPlanStep.Status.init(rawValue:)) ?? .pending
            return LinearAgentPlanStep(content: content, status: status)
        }
    }
}

/// `AgentActivityContent`: one union member's fields.
private struct WireActivityContent: Decodable {
    var typename: String
    var body: String?
    var action: String?
    var parameter: String?
    var result: String?

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case body
        case action
        case parameter
        case result
    }
}

private struct WireAgentActivity: Decodable {
    var id: String
    var createdAt: Date
    var ephemeral: Bool?
    var signal: String?
    var user: WireUser?
    var sourceComment: WireComment?
    var content: WireActivityContent

    var model: LinearAgentActivity {
        let body = content.body ?? ""
        let kind: LinearAgentActivity.Content = switch content.typename {
        case "AgentActivityThoughtContent": .thought(body)
        case "AgentActivityActionContent":
            .action(action: content.action ?? "", parameter: content.parameter ?? "", result: content.result)
        case "AgentActivityResponseContent": .response(body)
        case "AgentActivityErrorContent": .error(body)
        case "AgentActivityElicitationContent": .elicitation(body)
        case "AgentActivityPromptContent": .prompt(body)
        default: .unsupported(content.typename)
        }
        let isPrompt = if case .prompt = kind {
            true
        } else {
            false
        }
        return LinearAgentActivity(
            id: id,
            createdAt: createdAt,
            content: kind,
            ephemeral: ephemeral ?? false,
            signal: signal.flatMap(LinearAgentActivity.Signal.init(rawValue:)),
            author: user?.person(preferName: !isPrompt),
            sourceCommentID: sourceComment?.id
        )
    }
}
