import Foundation

/// Something that runs an AI agent for LinUI: Codex over the Agent Client
/// Protocol today; Claude Code over ACP, an OpenAI-compatible API or Apple's
/// on-device model later.
///
/// A backend only answers prompts. It never writes to Linear or GitHub:
/// callers turn its replies into suggestions the user confirms.
///
/// Lifecycle: `startSession` (launching whatever the backend needs on first
/// use), any number of `AgentSession.prompt` calls, then `shutdown`.
public protocol AgentBackend: Sendable {
    var kind: AgentBackendKind { get }

    /// Starts a conversation. Throws `AgentError` when the backend can't
    /// start, for example when its binary isn't installed.
    func startSession() async throws -> any AgentSession

    /// Ends every session and stops the backend's process, if it has one.
    /// Prompts still running fail with `AgentError.shutDown`.
    func shutdown() async
}

/// One conversation with an agent.
public protocol AgentSession: Sendable {
    var id: String { get }

    /// Sends one prompt and waits for the whole reply. Throws `AgentError`,
    /// including `.cancelled` after `cancel()` or when the calling task is
    /// cancelled.
    func prompt(_ prompt: AgentPrompt) async throws -> AgentReply

    /// Like `prompt(_:)`, and calls `onText` with each piece of the reply as
    /// the agent writes it, for progress. The reply is still only usable once
    /// it is complete. Sessions that can't stream call `onText` never.
    func prompt(_ prompt: AgentPrompt, onText: @escaping @Sendable (String) -> Void) async throws
        -> AgentReply

    /// Like `prompt(_:)`, and calls `events` with everything the agent
    /// reports while it answers: reply and thought chunks, tool calls, its
    /// plan, usage and refused permission requests (`AgentSessionEvent`).
    /// Sessions that only stream text send `.message` events; sessions that
    /// can't stream send none.
    func prompt(
        _ prompt: AgentPrompt,
        events: @escaping @Sendable (AgentSessionEvent) -> Void
    ) async throws -> AgentReply

    /// Asks the agent to stop the prompt in progress. Does nothing when no
    /// prompt is running.
    func cancel() async
}

public extension AgentSession {
    func prompt(
        _ prompt: AgentPrompt,
        onText _: @escaping @Sendable (String) -> Void
    ) async throws -> AgentReply {
        try await self.prompt(prompt)
    }

    func prompt(
        _ prompt: AgentPrompt,
        events: @escaping @Sendable (AgentSessionEvent) -> Void
    ) async throws -> AgentReply {
        try await self.prompt(prompt, onText: { events(.message($0)) })
    }
}

/// What LinUI asks: instructions, the context they are about, and,
/// optionally, the JSON shape the answer must have.
public struct AgentPrompt: Equatable, Sendable {
    public var instructions: String
    public var context: [AgentContextItem]
    /// A JSON Schema for the reply. When set, the agent is asked to answer
    /// with JSON only, and `AgentReply.structured` holds the parsed value.
    public var outputSchema: JSONValue?

    public init(instructions: String, context: [AgentContextItem] = [], outputSchema: JSONValue? = nil) {
        self.instructions = instructions
        self.context = context
        self.outputSchema = outputSchema
    }

    /// The prompt as one Markdown text, for backends that take plain text.
    public var text: String {
        var parts = [instructions.trimmingCharacters(in: .whitespacesAndNewlines)]
        for item in context {
            parts.append("## \(item.title)\n\n\(item.body)")
        }
        if let outputSchema, let data = try? outputSchema.encoded(),
           let schema = String(bytes: data, encoding: .utf8)
        {
            parts.append("""
            ## Reply format

            Reply with one JSON value that matches this JSON Schema, and nothing else: \
            no Markdown fences, no commentary. Do not run commands or edit files.

            \(schema)
            """)
        }
        return parts.joined(separator: "\n\n")
    }
}

/// One piece of context, such as a notification or an issue's comments.
public struct AgentContextItem: Equatable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

/// The agent's answer to one prompt.
public struct AgentReply: Equatable, Sendable {
    /// Everything the agent said, joined.
    public var text: String
    /// `text` parsed as JSON when the prompt asked for structured output.
    public var structured: JSONValue?
    public var stopReason: AgentStopReason

    public init(text: String, structured: JSONValue? = nil, stopReason: AgentStopReason = .endTurn) {
        self.text = text
        self.structured = structured
        self.stopReason = stopReason
    }

    /// Builds the reply for `prompt`: when it asked for structured output,
    /// `text` must hold JSON, or this throws `AgentError.invalidOutput`.
    public static func answering(
        _ prompt: AgentPrompt,
        text: String,
        stopReason: AgentStopReason = .endTurn
    ) throws -> AgentReply {
        guard prompt.outputSchema != nil else {
            return AgentReply(text: text, stopReason: stopReason)
        }
        guard let structured = StructuredOutput.parse(text) else {
            throw AgentError.invalidOutput(text)
        }
        return AgentReply(text: text, structured: structured, stopReason: stopReason)
    }
}

/// Why the agent stopped (ACP's `StopReason`). Cancelled turns throw
/// `AgentError.cancelled` instead of returning.
public enum AgentStopReason: String, Equatable, Sendable {
    case endTurn = "end_turn"
    case maxTokens = "max_tokens"
    case maxTurnRequests = "max_turn_requests"
    case refusal
    case cancelled
}

/// Pulls a JSON value out of an agent's text reply. Agents asked for "JSON
/// only" still sometimes wrap it in a Markdown fence or add a sentence.
public enum StructuredOutput {
    public static func parse(_ text: String) -> JSONValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = decode(trimmed) {
            return value
        }
        if let fenced = fencedBlock(in: trimmed), let value = decode(fenced) {
            return value
        }
        return outermostObject(in: trimmed).flatMap(decode)
    }

    private static func decode(_ text: String) -> JSONValue? {
        guard !text.isEmpty, let value = try? JSONValue(data: Data(text.utf8)) else {
            return nil
        }
        switch value {
        case .object, .array:
            return value
        default:
            return nil
        }
    }

    /// The body of the first ``` fence.
    private static func fencedBlock(in text: String) -> String? {
        guard let open = text.range(of: "```") else {
            return nil
        }
        let afterOpen = text[open.upperBound...]
        guard let lineEnd = afterOpen.firstIndex(where: \.isNewline),
              let close = afterOpen[lineEnd...].range(of: "```")
        else {
            return nil
        }
        return String(afterOpen[lineEnd ..< close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// From the first `{` to the last `}`.
    private static func outermostObject(in text: String) -> String? {
        guard let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last else {
            return nil
        }
        return String(text[first ... last])
    }
}
