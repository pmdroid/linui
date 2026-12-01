import Foundation

/// Something an agent reported while it answered a prompt, beyond the reply
/// text: what the Agent sessions panel shows live.
///
/// ACP sends these as `session/update` notifications (and
/// `session/request_permission` requests). `ACPSessionUpdates` turns them
/// into events; backends that can't report them send none.
public enum AgentSessionEvent: Equatable, Sendable {
    /// A piece of the reply (`agent_message_chunk`).
    case message(String)
    /// A piece of the agent's reasoning (`agent_thought_chunk`).
    case thought(String)
    /// A tool call started (`tool_call`).
    case toolCall(AgentToolCall)
    /// A tool call changed: its status, title or output (`tool_call_update`).
    case toolCallUpdate(AgentToolCallUpdate)
    /// The agent's plan, all entries each time (`plan`).
    case plan([AgentPlanEntry])
    /// Token counts or context window use.
    case usage(AgentUsage)
    /// The agent asked to do something. LinUI always refuses; the event
    /// records what was asked and the answer.
    case permissionRequest(AgentPermissionRequest)
}

public enum AgentToolCallStatus: String, Equatable, Sendable, Codable {
    case pending
    case inProgress = "in_progress"
    case completed
    case failed

    public var isFinished: Bool {
        self == .completed || self == .failed
    }
}

/// One tool call, such as reading a file or running a search.
public struct AgentToolCall: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var title: String
    /// ACP's `ToolKind`: read, edit, search, execute, fetch, think, other…
    public var kind: String?
    public var status: AgentToolCallStatus
    /// Where it looked: file paths, with a line when there is one.
    public var locations: [String]
    /// What it returned, as text.
    public var output: String?

    public init(
        id: String,
        title: String,
        kind: String? = nil,
        status: AgentToolCallStatus = .pending,
        locations: [String] = [],
        output: String? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.status = status
        self.locations = locations
        self.output = output
    }

    /// Applies an update for this call. Fields the update leaves out stay.
    public mutating func apply(_ update: AgentToolCallUpdate) {
        if let title = update.title, !title.isEmpty {
            self.title = title
        }
        if let kind = update.kind {
            self.kind = kind
        }
        if let status = update.status {
            self.status = status
        }
        if let locations = update.locations, !locations.isEmpty {
            self.locations = locations
        }
        if let output = update.output {
            self.output = output
        }
    }
}

/// The fields of a tool call that changed. Nil means unchanged.
public struct AgentToolCallUpdate: Equatable, Sendable {
    public var id: String
    public var title: String?
    public var kind: String?
    public var status: AgentToolCallStatus?
    public var locations: [String]?
    public var output: String?

    public init(
        id: String,
        title: String? = nil,
        kind: String? = nil,
        status: AgentToolCallStatus? = nil,
        locations: [String]? = nil,
        output: String? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.status = status
        self.locations = locations
        self.output = output
    }

    /// A call first heard of through an update.
    public var asToolCall: AgentToolCall {
        AgentToolCall(
            id: id,
            title: title ?? "Tool call",
            kind: kind,
            status: status ?? .pending,
            locations: locations ?? [],
            output: output
        )
    }
}

/// One step of the agent's plan.
public struct AgentPlanEntry: Equatable, Sendable, Codable {
    public enum Status: String, Equatable, Sendable, Codable {
        case pending
        case inProgress = "in_progress"
        case completed
    }

    public var content: String
    public var status: Status
    /// high, medium or low, as the agent sent it.
    public var priority: String?

    public init(content: String, status: Status = .pending, priority: String? = nil) {
        self.content = content
        self.status = status
        self.priority = priority
    }
}

/// Tokens a prompt turn used, and how full the context window is. Agents
/// send what they know; the rest stays nil.
public struct AgentUsage: Equatable, Sendable, Codable {
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var contextUsed: Int?
    public var contextSize: Int?

    public init(
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        contextUsed: Int? = nil,
        contextSize: Int? = nil
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.contextUsed = contextUsed
        self.contextSize = contextSize
    }

    public var isEmpty: Bool {
        inputTokens == nil && outputTokens == nil && contextUsed == nil && contextSize == nil
    }

    /// Token counts add up over a run's prompt turns; the context window
    /// numbers are replaced by the newest.
    public func adding(_ other: AgentUsage) -> AgentUsage {
        AgentUsage(
            inputTokens: Self.sum(inputTokens, other.inputTokens),
            outputTokens: Self.sum(outputTokens, other.outputTokens),
            contextUsed: other.contextUsed ?? contextUsed,
            contextSize: other.contextSize ?? contextSize
        )
    }

    /// "~4.2k input · ~1.1k output tokens", or the context window use.
    public var summary: String? {
        var parts: [String] = []
        if let inputTokens {
            parts.append("~\(Self.compact(inputTokens)) input")
        }
        if let outputTokens {
            parts.append("~\(Self.compact(outputTokens)) output")
        }
        if !parts.isEmpty {
            return parts.joined(separator: " · ") + " tokens"
        }
        if let contextUsed {
            let size = contextSize.map { " of \(Self.compact($0))" } ?? ""
            return "~\(Self.compact(contextUsed))\(size) context tokens"
        }
        return nil
    }

    /// 950 → "950", 4210 → "4.2k", 1_250_000 → "1.3M".
    public static func compact(_ count: Int) -> String {
        switch count {
        case ..<1000:
            "\(count)"
        case ..<1_000_000:
            oneDecimal(Double(count) / 1000) + "k"
        default:
            oneDecimal(Double(count) / 1_000_000) + "M"
        }
    }

    private static func oneDecimal(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))" : "\(rounded)"
    }

    private static func sum(_ lhs: Int?, _ rhs: Int?) -> Int? {
        switch (lhs, rhs) {
        case (nil, nil): nil
        default: (lhs ?? 0) + (rhs ?? 0)
        }
    }
}

/// A `session/request_permission` the agent sent, and how LinUI answered.
public struct AgentPermissionRequest: Equatable, Sendable, Codable {
    /// The tool call it is about, if the agent said.
    public var toolCallID: String?
    /// What it wanted to do: the tool call's title.
    public var title: String
    /// The choices it offered, by name.
    public var options: [String]
    /// The answer LinUI sent: always a refusal.
    public var answer: String

    public init(toolCallID: String? = nil, title: String, options: [String] = [], answer: String) {
        self.toolCallID = toolCallID
        self.title = title
        self.options = options
        self.answer = answer
    }
}
