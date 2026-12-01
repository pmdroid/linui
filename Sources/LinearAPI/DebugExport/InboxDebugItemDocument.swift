import Foundation
import LinUICore

/// One row of a debug export, before redaction:
///
/// - `id`, `type`, `typename` (`__typename` from the raw node)
/// - `raw`: the node exactly as Linear sent it, and which response it came
///   from (`capture` or `refetch`), or `unavailable` with the reason
/// - `decoded`: the `InboxItem` LinUI's decoder makes from that response
/// - `cached`: the offline cache's record, as the `CachedInboxItem` payload
/// - `shown`: the `InboxItem` the app shows now (local read, snooze and
///   archive changes included)
/// - `display`: title, summary, snippet, event label, category, actor, URL…
/// - `matches`: whether decoded, cached and shown agree
/// - `report`: `missingData`, `findings` (nil and fallback fields), `nilFields`,
///   `rawKeysNotDecoded` (keys Linear sent that the decoder drops) and
///   `queryGaps` (what the live query doesn't ask for this type)
enum InboxDebugItemDocument {
    static func make(
        item: InboxItem,
        raw: RawNode?,
        cached: InboxItem?,
        cacheAvailable: Bool,
        rawNote: String?
    ) throws -> DebugJSON {
        let typename = raw?.node["__typename"]?.stringValue
        var findings = item.diagnosis.findings
        let dropped = raw.map(droppedKeys(in:)) ?? []
        for key in dropped {
            findings.append(InboxDataFinding(
                field: key,
                problem: .dropped,
                note: "Linear sent \(key), but the inbox decoder has no field for it.",
                expected: true
            ))
        }
        let report: [String: DebugJSON] = try [
            "missingData": .bool(findings.contains { $0.expected }),
            "findings": DebugJSON(encoding: findings),
            "nilFields": DebugJSON(encoding: item.diagnosis.nilFields),
            "rawKeysNotDecoded": DebugJSON(encoding: dropped),
            "queryGaps": DebugJSON(encoding: queryGaps(for: item, typename: typename)),
        ]
        return try .object([
            "id": .string(item.id),
            "type": .string(item.type),
            "typename": typename.map(DebugJSON.string) ?? .null,
            "raw": rawSection(raw, note: rawNote),
            "decoded": raw?.decoded.map { try DebugJSON(encoding: $0) } ?? .null,
            "cached": cachedSection(cached, available: cacheAvailable),
            "shown": DebugJSON(encoding: item),
            "display": display(item),
            "matches": .object([
                "decodedEqualsShown": raw?.decoded.map { .bool($0 == item) } ?? .null,
                "cachedEqualsDecoded": compare(cached, raw?.decoded),
                "cachedEqualsShown": cached.map { .bool($0 == item) } ?? .null,
            ]),
            "report": .object(report),
        ])
    }

    private static func rawSection(_ raw: RawNode?, note: String?) -> DebugJSON {
        guard let raw else {
            return .object([
                "source": .string("unavailable"),
                "reason": .string(note ?? "The row was in no captured or re-fetched inbox response."),
            ])
        }
        let response = raw.page.response
        return .object([
            "source": .string(response.source.rawValue),
            "capturedAt": .string(ISO8601DateFormatter().string(from: response.capturedAt)),
            "response": .string(raw.page.bodyPath),
            "decodeError": raw.page.decodeError.map(DebugJSON.string) ?? .null,
            "node": raw.node,
        ])
    }

    private static func cachedSection(_ cached: InboxItem?, available: Bool) throws -> DebugJSON {
        guard let cached else {
            return .object([
                "status": .string(available ? "not cached" : "no cache"),
            ])
        }
        return try .object([
            "status": .string("cached"),
            "formatVersion": .int(WorkspaceCacheFormat.version),
            "payload": DebugJSON(data: WorkspaceCacheFormat.encode(cached)),
        ])
    }

    private static func compare(_ lhs: InboxItem?, _ rhs: InboxItem?) -> DebugJSON {
        guard let lhs, let rhs else {
            return .null
        }
        return .bool(lhs == rhs)
    }

    /// The fields the list row and detail pane compute.
    private static func display(_ item: InboxItem) -> DebugJSON {
        func optional(_ value: String?) -> DebugJSON {
            value.map(DebugJSON.string) ?? .null
        }
        return .object([
            "title": .string(item.title),
            "summary": .string(item.summary),
            "snippet": .string(item.snippet),
            "eventLabel": .string(item.eventLabel),
            "kind": .string(String(describing: item.kind)),
            "category": .string(item.category.rawValue),
            "notificationCategory": optional(item.notificationCategory),
            "actor": .object([
                "id": .string(item.actor.id),
                "displayName": .string(item.actor.displayName),
                "avatarURL": optional(item.actor.avatarURL?.absoluteString),
                "isBot": item.actorIsBot.map(DebugJSON.bool) ?? .null,
                "isPlaceholder": .bool(InboxPlaceholder.isActor(item.actor)),
            ]),
            "url": optional(item.url?.absoluteString),
            "commentURL": optional(item.message.comment?.url?.absoluteString),
            "projectUpdateURL": optional(item.message.projectUpdate?.url?.absoluteString),
            "issueIdentifier": optional(item.issueIdentifier),
            "projectName": optional(item.projectName),
        ])
    }

    /// Keys in the raw node the decoder doesn't read, nested ones as `a.b`
    /// are not listed: only the node's own keys.
    private static func droppedKeys(in raw: RawNode) -> [String] {
        let known = InboxNotificationsDecoder.nodeKeys
        return (raw.node.objectValue?.keys).map { keys in
            keys.filter { !known.contains($0) }.sorted()
        } ?? []
    }

    /// What `LinearInboxClient.inboxQuery` doesn't ask for this row's type.
    /// Read from the query text, so a gap disappears once the query asks.
    static func queryGaps(
        for item: InboxItem,
        typename: String?,
        query: String = LinearInboxClient.inboxQuery
    )
        -> [String]
    {
        var gaps: [String] = []
        if InboxPlaceholder.isActor(item.actor), !query.contains("externalUserActor") {
            gaps.append("The query asks for actor and botActor only, not externalUserActor.")
        }
        let name = typename ?? typenameGuess(for: item.category)
        switch name {
        case "PullRequestNotification" where !query.contains("pullRequestCommentId"):
            gaps.append(
                "PullRequestNotification: the query asks only for pullRequestId, not pullRequestCommentId. "
                    + "Linear's public API has no pull request title, repository, number or URL."
            )
        case "DocumentNotification" where !query.contains("commentId"):
            gaps.append("DocumentNotification: the query asks only for documentId, not commentId.")
        case "InitiativeNotification" where !query.contains("initiativeUpdate"):
            gaps.append("InitiativeNotification: the query asks only for initiative { id name }, "
                + "not comment or initiativeUpdate, and the decoder has no initiativeUpdate field.")
        default:
            break
        }
        if let name, !query.contains("... on \(name)") {
            gaps.append("\(name): the query has no inline fragment for this type, "
                + "so only Notification interface fields come back.")
        }
        if typename == nil {
            gaps.append("No raw node, so __typename is guessed from the decoded category.")
        }
        return gaps
    }

    private static func typenameGuess(for category: InboxCategory) -> String? {
        switch category {
        case .issue: "IssueNotification"
        case .project: "ProjectNotification"
        case .pullRequest: "PullRequestNotification"
        case .document: "DocumentNotification"
        case .initiative: "InitiativeNotification"
        case .system, .unknown: nil
        }
    }
}
