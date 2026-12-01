import Foundation
import LinUICore

/// How soon a notification needs the user. LinUI owns this scale; the agent
/// picks one value per notification.
public enum TriagePriority: String, CaseIterable, Codable, Sendable {
    case urgent
    case soon
    case later
    case ignore

    public var title: String {
        switch self {
        case .urgent: "Urgent"
        case .soon: "Soon"
        case .later: "Later"
        case .ignore: "Ignore"
        }
    }
}

/// The kinds of action the agent may suggest. Anything else in a reply is
/// dropped. The raw values are what the agent writes.
public enum TriageActionKind: String, CaseIterable, Codable, Sendable {
    case archive
    case snooze
    case markRead = "mark_read"
    case reply
    case openPullRequest = "open_pr"
    case openIssue = "open_issue"
    case assign
}

/// One suggested action. LinUI never runs one by itself: the user picks it,
/// and actions that change Linear (`changesLinear`) are confirmed first.
public enum TriageAction: Equatable, Hashable, Sendable, Codable {
    case archive
    case snooze(SnoozePreset)
    case markRead
    /// Fills the reply composer with `draft`. Nothing is sent until the user sends it.
    case reply(draft: String)
    case openPullRequest
    case openIssue
    /// Assigns the notification's issue to the signed-in user.
    case assignToMe

    public var kind: TriageActionKind {
        switch self {
        case .archive: .archive
        case .snooze: .snooze
        case .markRead: .markRead
        case .reply: .reply
        case .openPullRequest: .openPullRequest
        case .openIssue: .openIssue
        case .assignToMe: .assign
        }
    }

    /// The chip label.
    public var title: String {
        switch self {
        case .archive: "Archive"
        case let .snooze(preset): "Snooze \(Self.snoozeTitle(preset))"
        case .markRead: "Mark read"
        case .reply: "Reply"
        case .openPullRequest: "Open PR"
        case .openIssue: "Open issue"
        case .assignToMe: "Assign to me"
        }
    }

    public var symbolName: String {
        switch self {
        case .archive: "archivebox"
        case .snooze: "clock"
        case .markRead: "checkmark.circle"
        case .reply: "arrowshape.turn.up.left"
        case .openPullRequest: "arrow.triangle.pull"
        case .openIssue: "arrow.up.right.square"
        case .assignToMe: "person.crop.circle.badge.checkmark"
        }
    }

    /// True for actions that write to Linear. They need the user's confirmation.
    public var changesLinear: Bool {
        switch self {
        case .archive, .snooze, .markRead, .assignToMe: true
        case .reply, .openPullRequest, .openIssue: false
        }
    }

    private static func snoozeTitle(_ preset: SnoozePreset) -> String {
        switch preset {
        case .oneHour: "1 hour"
        case .tomorrow: "until tomorrow"
        case .nextWeek: "until next week"
        }
    }
}

/// The agent's verdict on one notification, for one revision of it.
public struct TriageSuggestion: Equatable, Sendable, Codable {
    public var notificationID: String
    /// `InboxItem.revision` when the agent looked. A newer revision is triaged again.
    public var revision: Date
    public var priority: TriagePriority
    /// One line for the row.
    public var summary: String
    /// Optional longer explanation for the detail pane.
    public var reason: String?
    public var actions: [TriageAction]

    public init(
        notificationID: String,
        revision: Date,
        priority: TriagePriority,
        summary: String,
        reason: String? = nil,
        actions: [TriageAction] = []
    ) {
        self.notificationID = notificationID
        self.revision = revision
        self.priority = priority
        self.summary = summary
        self.reason = reason
        self.actions = actions
    }
}

/// The JSON LinUI asks the agent for, and the tolerant reader for it.
///
/// Reply shape: `{"items": [{"id", "priority", "summary", "reason"?,
/// "actions": [{"type", "snooze"?, "draft"?}]}]}`. Entries for ids LinUI
/// didn't ask about, without a known priority or without a summary are
/// dropped. Unknown action types, snoozes without a known preset, empty
/// reply drafts, duplicates and actions the notification can't take are
/// dropped too.
public enum TriageSchema {
    public static let maxSummaryLength = 160
    public static let maxReasonLength = 600
    public static let maxDraftLength = 2000
    public static let maxActions = 4

    /// JSON Schema sent with every triage prompt.
    public static let outputSchema: JSONValue = [
        "type": "object",
        "required": ["items"],
        "properties": [
            "items": [
                "type": "array",
                "items": [
                    "type": "object",
                    "required": ["id", "priority", "summary", "actions"],
                    "properties": [
                        "id": ["type": "string", "description": "The notification id from the context."],
                        "priority": ["enum": .array(TriagePriority.allCases.map { .string($0.rawValue) })],
                        "summary": [
                            "type": "string",
                            "maxLength": .number(Double(maxSummaryLength)),
                            "description": "One line: why this matters to the user, or why it doesn't.",
                        ],
                        "reason": ["type": "string", "description": "Optional, up to three sentences."],
                        "actions": [
                            "type": "array",
                            "maxItems": .number(Double(maxActions)),
                            "items": actionSchema,
                        ],
                    ],
                ],
            ],
        ],
    ]

    private static let actionSchema: JSONValue = [
        "type": "object",
        "required": ["type"],
        "properties": [
            "type": ["enum": .array(TriageActionKind.allCases.map { .string($0.rawValue) })],
            "snooze": [
                "enum": .array(SnoozePreset.allCases.map { .string($0.rawValue) }),
                "description": "Required for snooze.",
            ],
            "draft": ["type": "string", "description": "Required for reply: the reply text, in Markdown."],
        ],
    ]

    /// Reads the agent's reply for `requests`, keyed by notification id.
    /// Notifications missing from the result got no usable answer.
    public static func decode(
        _ value: JSONValue,
        for requests: [TriageRequest]
    ) -> [String: TriageSuggestion] {
        let entries: [JSONValue] = value["items"]?.arrayValue ?? value.arrayValue ?? []
        let byID = Dictionary(requests.map { ($0.item.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [String: TriageSuggestion] = [:]
        for entry in entries {
            guard let id = entry["id"]?.stringValue, let request = byID[id], result[id] == nil,
                  let suggestion = suggestion(from: entry, for: request)
            else {
                continue
            }
            result[id] = suggestion
        }
        return result
    }

    static func suggestion(from entry: JSONValue, for request: TriageRequest) -> TriageSuggestion? {
        guard let rawPriority = entry["priority"]?.stringValue?.lowercased(),
              let priority = TriagePriority(rawValue: rawPriority),
              let summary = entry["summary"]?.stringValue.map(oneLine), !summary.isEmpty
        else {
            return nil
        }
        let reason = entry["reason"]?.stringValue
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : String($0.prefix(maxReasonLength)) }
        var actions: [TriageAction] = []
        for raw in entry["actions"]?.arrayValue ?? [] {
            guard let action = action(from: raw), request.allows(action.kind),
                  !actions.contains(where: { $0.kind == action.kind })
            else {
                continue
            }
            actions.append(action)
        }
        return TriageSuggestion(
            notificationID: request.item.id,
            revision: request.item.revision,
            priority: priority,
            summary: String(summary.prefix(maxSummaryLength)),
            reason: reason,
            actions: Array(actions.prefix(maxActions))
        )
    }

    /// Accepts `{"type": "archive"}` and the bare string `"archive"`.
    static func action(from raw: JSONValue) -> TriageAction? {
        guard let type = (raw["type"] ?? raw).stringValue, let kind = TriageActionKind(rawValue: type) else {
            return nil
        }
        switch kind {
        case .archive:
            return .archive
        case .snooze:
            return raw["snooze"]?.stringValue.flatMap(SnoozePreset.init(rawValue:)).map(TriageAction.snooze)
        case .markRead:
            return .markRead
        case .reply:
            let draft = raw["draft"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return draft.isEmpty ? nil : .reply(draft: String(draft.prefix(maxDraftLength)))
        case .openPullRequest:
            return .openPullRequest
        case .openIssue:
            return .openIssue
        case .assign:
            return .assignToMe
        }
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
