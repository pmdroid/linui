import Foundation

/// Reads ACP `session/update` payloads, `session/request_permission` params
/// and prompt results into `AgentSessionEvent`s. Shapes follow
/// https://agentclientprotocol.com/protocol/schema; unknown updates (such as
/// `available_commands_update`) give no event.
enum ACPSessionUpdates {
    static func event(from update: JSONValue) -> AgentSessionEvent? {
        switch update["sessionUpdate"]?.stringValue {
        case "agent_message_chunk":
            text(of: update["content"]).map(AgentSessionEvent.message)
        case "agent_thought_chunk":
            text(of: update["content"]).map(AgentSessionEvent.thought)
        case "tool_call":
            toolCallUpdate(update).map { .toolCall($0.asToolCall) }
        case "tool_call_update":
            toolCallUpdate(update).map(AgentSessionEvent.toolCallUpdate)
        case "plan":
            .plan(planEntries(update["entries"]))
        case "usage_update":
            usage(update).map(AgentSessionEvent.usage)
        default:
            nil
        }
    }

    /// The `usage` of a `session/prompt` result, when the agent sent one.
    static func promptUsage(_ result: JSONValue) -> AgentUsage? {
        result["usage"].flatMap(usage)
    }

    /// A permission request and the answer LinUI is about to send.
    static func permissionRequest(_ params: JSONValue, answer: JSONValue?) -> AgentPermissionRequest {
        let toolCall = params["toolCall"]
        let options = params["options"]?.arrayValue ?? []
        let chosen = answer.flatMap { id in options.first { $0["optionId"] == id } }
        let answerText = chosen?["name"]?.stringValue
            ?? chosen?["kind"]?.stringValue
            ?? "Cancelled"
        return AgentPermissionRequest(
            toolCallID: toolCall?["toolCallId"]?.stringValue,
            title: toolCall?["title"]?.stringValue ?? "Permission",
            options: options.compactMap { $0["name"]?.stringValue },
            answer: "Refused (\(answerText))"
        )
    }

    // MARK: Parts

    /// The text of a content block. Images, audio and resources become a
    /// short placeholder.
    static func text(of content: JSONValue?) -> String? {
        guard let content else {
            return nil
        }
        switch content["type"]?.stringValue {
        case "text":
            return content["text"]?.stringValue
        case "resource_link":
            return content["uri"]?.stringValue.map { "[\($0)]" }
        case "resource":
            return content["resource"]?["text"]?.stringValue
        case let .some(type):
            return "[\(type)]"
        case .none:
            return nil
        }
    }

    private static func toolCallUpdate(_ update: JSONValue) -> AgentToolCallUpdate? {
        guard let id = update["toolCallId"]?.stringValue else {
            return nil
        }
        return AgentToolCallUpdate(
            id: id,
            title: update["title"]?.stringValue,
            kind: update["kind"]?.stringValue,
            status: update["status"]?.stringValue.flatMap(AgentToolCallStatus.init(rawValue:)),
            locations: update["locations"]?.arrayValue.map(locations),
            output: toolOutput(update)
        )
    }

    private static func locations(_ values: [JSONValue]) -> [String] {
        values.compactMap { location in
            guard let path = location["path"]?.stringValue else {
                return nil
            }
            return location["line"]?.intValue.map { "\(path):\($0)" } ?? path
        }
    }

    /// The call's `content` as text, else its `rawOutput`.
    private static func toolOutput(_ update: JSONValue) -> String? {
        if let content = update["content"]?.arrayValue, !content.isEmpty {
            let parts = content.compactMap { item -> String? in
                switch item["type"]?.stringValue {
                case "content":
                    return text(of: item["content"])
                case "diff":
                    let path = item["path"]?.stringValue ?? "file"
                    let newText = item["newText"]?.stringValue ?? ""
                    return "Diff of \(path)\n\(newText)"
                case "terminal":
                    return "[terminal]"
                default:
                    return nil
                }
            }
            return parts.isEmpty ? nil : parts.joined(separator: "\n")
        }
        switch update["rawOutput"] {
        case let .string(text)?:
            return text
        case let .some(value) where value != .null:
            return (try? value.encoded()).flatMap { String(bytes: $0, encoding: .utf8) }
        default:
            return nil
        }
    }

    private static func planEntries(_ value: JSONValue?) -> [AgentPlanEntry] {
        (value?.arrayValue ?? []).compactMap { entry in
            guard let content = entry["content"]?.stringValue else {
                return nil
            }
            return AgentPlanEntry(
                content: content,
                status: entry["status"]?.stringValue
                    .flatMap(AgentPlanEntry.Status.init(rawValue:)) ?? .pending,
                priority: entry["priority"]?.stringValue
            )
        }
    }

    /// Prompt results carry `inputTokens`/`outputTokens` (snake_case from
    /// some agents); `usage_update` carries the context window's `used` and
    /// `size`.
    private static func usage(_ value: JSONValue) -> AgentUsage? {
        func int(_ keys: String...) -> Int? {
            keys.lazy.compactMap { value[$0]?.intValue }.first
        }
        let usage = AgentUsage(
            inputTokens: int("inputTokens", "input_tokens"),
            outputTokens: int("outputTokens", "output_tokens"),
            contextUsed: int("used"),
            contextSize: int("size")
        )
        return usage.isEmpty ? nil : usage
    }
}
