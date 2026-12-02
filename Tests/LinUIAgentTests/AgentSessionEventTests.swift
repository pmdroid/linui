import Foundation
@testable import LinUIAgent
import Testing

extension ScriptedAgent {
    /// A `session/update` notification for session-1.
    static func update(_ update: JSONValue, session: String = "session-1") -> JSONValue {
        [
            "jsonrpc": "2.0",
            "method": "session/update",
            "params": ["sessionId": .string(session), "update": update],
        ]
    }

    static func thought(_ text: String) -> JSONValue {
        update(["sessionUpdate": "agent_thought_chunk", "content": ["type": "text", "text": .string(text)]])
    }

    static let readToolCall: JSONValue = update([
        "sessionUpdate": "tool_call",
        "toolCallId": "call-1",
        "title": "Read ConflictResolver.swift",
        "kind": "read",
        "status": "in_progress",
        "locations": [["path": "Sources/ConflictResolver.swift", "line": 12]],
    ])

    static let readToolCallDone: JSONValue = update([
        "sessionUpdate": "tool_call_update",
        "toolCallId": "call-1",
        "status": "completed",
        "content": [["type": "content", "content": ["type": "text", "text": "64 lines"]]],
    ])

    static let plan: JSONValue = update([
        "sessionUpdate": "plan",
        "entries": [
            ["content": "Outline core vs supporting files", "priority": "high", "status": "completed"],
            ["content": "Write Tests section", "priority": "medium", "status": "in_progress"],
        ],
    ])

    static let permissionRequest: JSONValue = [
        "jsonrpc": "2.0", "id": "perm-1", "method": "session/request_permission",
        "params": [
            "sessionId": "session-1",
            "toolCall": ["toolCallId": "call-2", "title": "Edit Package.swift"],
            "options": [
                ["optionId": "allow", "name": "Allow", "kind": "allow_once"],
                ["optionId": "reject", "name": "Reject", "kind": "reject_once"],
            ],
        ],
    ]

    /// initialize → session/new → a prompt answered with a thought, a tool
    /// call and its result, a plan, a refused permission request, two
    /// message chunks and a result with usage.
    static let eventful: Script = { message, agent in
        guard message["method"]?.stringValue == "session/prompt" else {
            return standard(message, agent)
        }
        return [
            thought("Looking at the resolver."),
            readToolCall,
            readToolCallDone,
            plan,
            permissionRequest,
            chunk(#"{"priority": "urgent", "#),
            chunk(#""summary": "Atlas Sync review"}"#),
            result(message["id"], [
                "stopReason": "end_turn",
                "usage": ["inputTokens": 4200, "outputTokens": 1100, "totalTokens": 5300],
            ]),
        ]
    }
}

/// Collects what a callback hears, from any thread.
final class Collected<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value] = []

    var values: [Value] {
        lock.withLock { storage }
    }

    func append(_ value: Value) {
        lock.withLock { storage.append(value) }
    }
}

/// `ACPClient.receiveUpdate` keeps thoughts, tool calls, plans, usage and
/// refused permission requests as session events (PAS-3089).
struct AgentSessionEventTests {
    private let prompt = AgentPrompt(instructions: "Triage.", outputSchema: ["type": "object"])

    private func session(_ agent: ScriptedAgent) async throws -> any AgentSession {
        try await ACPBackend(kind: .codexACP, workingDirectory: "/tmp") { agent }.startSession()
    }

    @Test func everyUpdateKindBecomesAnEvent() async throws {
        let agent = ScriptedAgent(script: ScriptedAgent.eventful)
        let events = Collected<AgentSessionEvent>()
        let reply = try await session(agent).prompt(prompt, events: { events.append($0) })

        #expect(reply.structured == ["priority": "urgent", "summary": "Atlas Sync review"])
        #expect(events.values == [
            .thought("Looking at the resolver."),
            .toolCall(AgentToolCall(
                id: "call-1",
                title: "Read ConflictResolver.swift",
                kind: "read",
                status: .inProgress,
                locations: ["Sources/ConflictResolver.swift:12"]
            )),
            .toolCallUpdate(AgentToolCallUpdate(id: "call-1", status: .completed, output: "64 lines")),
            .plan([
                AgentPlanEntry(
                    content: "Outline core vs supporting files",
                    status: .completed,
                    priority: "high"
                ),
                AgentPlanEntry(content: "Write Tests section", status: .inProgress, priority: "medium"),
            ]),
            .permissionRequest(AgentPermissionRequest(
                toolCallID: "call-2",
                title: "Edit Package.swift",
                options: ["Allow", "Reject"],
                answer: "Refused (Reject)"
            )),
            .message(#"{"priority": "urgent", "#),
            .message(#""summary": "Atlas Sync review"}"#),
            .usage(AgentUsage(inputTokens: 4200, outputTokens: 1100)),
        ])
    }

    @Test func permissionIsStillRefused() async throws {
        let agent = ScriptedAgent(script: ScriptedAgent.eventful)
        _ = try await session(agent).prompt(prompt, events: { _ in })
        let answer = try #require(agent.received.first { $0["id"] == "perm-1" })
        #expect(answer["result"] == ["outcome": ["outcome": "selected", "optionId": "reject"]])
    }

    @Test func onTextStillGetsOnlyTheReplyText() async throws {
        let agent = ScriptedAgent(script: ScriptedAgent.eventful)
        let texts = Collected<String>()
        let reply = try await session(agent).prompt(prompt, onText: { texts.append($0) })

        #expect(texts.values == [#"{"priority": "urgent", "#, #""summary": "Atlas Sync review"}"#])
        #expect(reply.text == texts.values.joined())
    }

    @Test func usageUpdatesReportTheContextWindow() {
        let event = ACPSessionUpdates.event(from: [
            "sessionUpdate": "usage_update",
            "used": 52000,
            "size": 200_000,
        ])
        #expect(event == .usage(AgentUsage(contextUsed: 52000, contextSize: 200_000)))
        #expect(AgentUsage(contextUsed: 52000, contextSize: 200_000).summary == "~52k of 200k context tokens")
        #expect(AgentUsage(inputTokens: 4210, outputTokens: 1100)
            .summary == "~4.2k input · ~1.1k output tokens")
    }

    @Test func unknownUpdatesAreIgnored() {
        #expect(ACPSessionUpdates.event(from: ["sessionUpdate": "available_commands_update"]) == nil)
        #expect(ACPSessionUpdates.event(from: ["sessionUpdate": "tool_call"]) == nil)
    }

    @Test func aSessionThatOnlyStreamsTextSendsMessageEvents() async throws {
        let backend = StreamingBackend { _ in "abcdefghij" }
        let events = Collected<AgentSessionEvent>()
        _ = try await backend.startSession().prompt(
            AgentPrompt(instructions: "x"),
            events: { events.append($0) }
        )
        #expect(events.values == [.message("abcdefg"), .message("hij")])
    }

    @Test func theTranscriptJoinsChunksAndUpdatesToolCallsInPlace() {
        var transcript = AgentTranscript()
        transcript.apply(.thought("a"))
        transcript.apply(.thought("b"))
        transcript.apply(.toolCall(AgentToolCall(id: "1", title: "Read", status: .pending)))
        transcript.apply(.message("Hello "))
        transcript.apply(.message("there"))
        transcript.apply(.toolCallUpdate(AgentToolCallUpdate(id: "1", status: .completed, output: "ok")))
        transcript.apply(.plan([AgentPlanEntry(content: "One")]))
        transcript.apply(.plan([AgentPlanEntry(content: "One", status: .completed)]))
        transcript.apply(.usage(AgentUsage(inputTokens: 10, outputTokens: 2)))
        transcript.apply(.usage(AgentUsage(inputTokens: 5, outputTokens: 1)))

        #expect(transcript.entries == [
            .thought("ab"),
            .toolCall(AgentToolCall(id: "1", title: "Read", status: .completed, output: "ok")),
            .message("Hello there"),
            .plan([AgentPlanEntry(content: "One", status: .completed)]),
        ])
        #expect(transcript.usage == AgentUsage(inputTokens: 15, outputTokens: 3))
        #expect(transcript.plainText.contains("- Read (completed)"))
        #expect(transcript.plainText.contains("- [x] One"))
    }
}

/// A backend whose sessions stream each reply in pieces through
/// `prompt(_:onText:)`, like ACP's `agent_message_chunk`s.
actor StreamingBackend: AgentBackend {
    nonisolated let kind = AgentBackendKind.codexACP
    private let answer: @Sendable (AgentPrompt) -> String
    private(set) var prompts: [AgentPrompt] = []

    init(answer: @escaping @Sendable (AgentPrompt) -> String) {
        self.answer = answer
    }

    func startSession() async throws -> any AgentSession {
        StreamingSession(backend: self)
    }

    func shutdown() async {}

    fileprivate func reply(to prompt: AgentPrompt) -> String {
        prompts.append(prompt)
        return answer(prompt)
    }
}

private struct StreamingSession: AgentSession {
    let id = "streaming"
    let backend: StreamingBackend

    func prompt(_ prompt: AgentPrompt) async throws -> AgentReply {
        try await self.prompt(prompt) { _ in }
    }

    func prompt(
        _ prompt: AgentPrompt,
        onText: @escaping @Sendable (String) -> Void
    ) async throws -> AgentReply {
        let text = await backend.reply(to: prompt)
        var rest = Substring(text)
        while !rest.isEmpty {
            onText(String(rest.prefix(7)))
            rest = rest.dropFirst(7)
        }
        return try AgentReply.answering(prompt, text: text)
    }

    func cancel() async {}
}
