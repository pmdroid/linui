import Foundation

/// What LinUI sent in one prompt, as the transcript keeps it: the
/// instructions, and the context items by title and body.
public struct AgentPromptRecord: Equatable, Sendable, Codable {
    public struct Item: Equatable, Sendable, Codable {
        public var title: String
        public var body: String

        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    public var instructions: String
    public var context: [Item]
    /// Whether the prompt asked for JSON matching a schema.
    public var asksForStructuredReply: Bool
    /// Characters left out by redaction, so the log still says how big it was.
    public var redactedCharacters: Int

    public init(
        instructions: String,
        context: [Item] = [],
        asksForStructuredReply: Bool = false,
        redactedCharacters: Int = 0
    ) {
        self.instructions = instructions
        self.context = context
        self.asksForStructuredReply = asksForStructuredReply
        self.redactedCharacters = redactedCharacters
    }

    public init(_ prompt: AgentPrompt) {
        self.init(
            instructions: prompt.instructions,
            context: prompt.context.map { Item(title: $0.title, body: $0.body) },
            asksForStructuredReply: prompt.outputSchema != nil
        )
    }

    /// Characters sent, counting redacted ones.
    public var size: Int {
        instructions.count + context.reduce(0) { $0 + $1.title.count + $1.body.count } + redactedCharacters
    }
}

/// One agent run's transcript, in the order things happened: what LinUI
/// asked, the agent's messages and thoughts, its tool calls (updated in
/// place as they finish), refused permission requests, its plan, and notes
/// such as "Stopped".
public struct AgentTranscript: Equatable, Sendable, Codable {
    public enum Entry: Equatable, Sendable, Codable {
        case prompt(AgentPromptRecord)
        /// A follow-up note the user typed in the panel.
        case steering(String)
        case message(String)
        case thought(String)
        case toolCall(AgentToolCall)
        case permission(AgentPermissionRequest)
        case plan([AgentPlanEntry])
        case notice(String)
    }

    public private(set) var entries: [Entry]
    /// Token counts summed over the run's prompts, and the latest context use.
    public private(set) var usage: AgentUsage?

    public init(entries: [Entry] = [], usage: AgentUsage? = nil) {
        self.entries = entries
        self.usage = usage
    }

    public var isEmpty: Bool {
        entries.isEmpty
    }

    public mutating func append(_ entry: Entry) {
        entries.append(entry)
    }

    /// Adds an event. Consecutive message or thought chunks join one entry;
    /// a tool call update changes its call where it is; a new plan replaces
    /// the previous one in place.
    public mutating func apply(_ event: AgentSessionEvent) {
        switch event {
        case let .message(text):
            appendChunk(text, isThought: false)
        case let .thought(text):
            appendChunk(text, isThought: true)
        case let .toolCall(call):
            applyToolCall(AgentToolCallUpdate(
                id: call.id,
                title: call.title,
                kind: call.kind,
                status: call.status,
                locations: call.locations,
                output: call.output
            ))
        case let .toolCallUpdate(update):
            applyToolCall(update)
        case let .plan(plan):
            if let index = entries.lastIndex(where: {
                if case .plan = $0 {
                    true
                } else {
                    false
                }
            }) {
                entries[index] = .plan(plan)
            } else {
                entries.append(.plan(plan))
            }
        case let .usage(turn):
            usage = (usage ?? AgentUsage()).adding(turn)
        case let .permissionRequest(request):
            entries.append(.permission(request))
        }
    }

    /// Joins `text` to the last entry when it is the same kind of chunk.
    private mutating func appendChunk(_ text: String, isThought: Bool) {
        switch entries.last {
        case let .message(previous)? where !isThought:
            entries[entries.count - 1] = .message(previous + text)
        case let .thought(previous)? where isThought:
            entries[entries.count - 1] = .thought(previous + text)
        default:
            entries.append(isThought ? .thought(text) : .message(text))
        }
    }

    private mutating func applyToolCall(_ update: AgentToolCallUpdate) {
        if let index = toolCallIndex(update.id), case var .toolCall(existing) = entries[index] {
            existing.apply(update)
            entries[index] = .toolCall(existing)
        } else {
            entries.append(.toolCall(update.asToolCall))
        }
    }

    /// The newest plan, if the agent sent one.
    public var plan: [AgentPlanEntry]? {
        for entry in entries.reversed() {
            if case let .plan(plan) = entry {
                return plan
            }
        }
        return nil
    }

    /// Everything the agent replied, joined.
    public var replyText: String {
        entries.compactMap { entry in
            if case let .message(text) = entry {
                return text
            }
            return nil
        }.joined(separator: "\n\n")
    }

    private func toolCallIndex(_ id: String) -> Int? {
        entries.lastIndex { entry in
            if case let .toolCall(call) = entry {
                return call.id == id
            }
            return false
        }
    }

    /// The transcript as Markdown-ish plain text, for Copy transcript.
    public var plainText: String {
        var parts = entries.map(Self.plainText)
        if let summary = usage?.summary {
            parts.append(summary)
        }
        return parts.joined(separator: "\n\n")
    }

    private static func plainText(_ entry: Entry) -> String {
        switch entry {
        case let .prompt(record):
            plainText(record)
        case let .steering(note):
            "## You\n\n\(note)"
        case let .message(text):
            text
        case let .thought(text):
            "> Thought: " + text.replacingOccurrences(of: "\n", with: "\n> ")
        case let .toolCall(call):
            plainText(call)
        case let .permission(request):
            "- Permission asked: \(request.title) · \(request.answer)"
        case let .plan(plan):
            "Plan:\n" + plan.map { "- [\($0.status == .completed ? "x" : " ")] \($0.content)" }
                .joined(separator: "\n")
        case let .notice(text):
            "_\(text)_"
        }
    }

    private static func plainText(_ record: AgentPromptRecord) -> String {
        var text = "## Prompt\n\n\(record.instructions)"
        for item in record.context {
            text += "\n\n### \(item.title)\n\n\(item.body)"
        }
        if record.redactedCharacters > 0 {
            text += "\n\n[\(record.redactedCharacters) characters of context redacted]"
        }
        return text
    }

    private static func plainText(_ call: AgentToolCall) -> String {
        var text = "- \(call.title) (\(call.status.rawValue))"
        if !call.locations.isEmpty {
            text += " · " + call.locations.joined(separator: ", ")
        }
        if let output = call.output, !output.isEmpty {
            text += "\n\n" + output
        }
        return text
    }
}
