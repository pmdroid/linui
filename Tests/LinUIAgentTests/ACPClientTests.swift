import Foundation
@testable import LinUIAgent
import Testing

struct ACPClientTests {
    private let triagePrompt = AgentPrompt(
        instructions: "Triage.",
        context: [AgentContextItem(title: "Notification", body: "Review requested")],
        outputSchema: ["type": "object"]
    )

    private func backend(_ agent: ScriptedAgent, promptTimeout: Duration = .seconds(30)) -> ACPBackend {
        ACPBackend(kind: .codexACP, workingDirectory: "/tmp/linui-agent", promptTimeout: promptTimeout) {
            agent
        }
    }

    @Test func runsInitializeThenSessionThenPrompt() async throws {
        let agent = ScriptedAgent()
        let backend = backend(agent)
        let session = try await backend.startSession()
        let reply = try await session.prompt(triagePrompt)

        #expect(session.id == "session-1")
        #expect(reply.structured == ["priority": "urgent", "summary": "Atlas Sync review"])
        #expect(reply.text == #"{"priority": "urgent", "summary": "Atlas Sync review"}"#)
        #expect(agent.received.compactMap { $0["method"]?.stringValue }
            == ["initialize", "session/new", "session/prompt"])

        let initialize = try #require(agent.received(method: "initialize").first)
        #expect(initialize["jsonrpc"] == "2.0")
        #expect(initialize["params"]?["protocolVersion"] == 1)
        #expect(initialize["params"]?["clientCapabilities"]
            == ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false])
        let newSession = try #require(agent.received(method: "session/new").first)
        #expect(newSession["params"] == ["cwd": "/tmp/linui-agent", "mcpServers": []])
        let prompt = try #require(agent.received(method: "session/prompt").first)
        #expect(prompt["params"]?["sessionId"] == "session-1")
        #expect(prompt["params"]?["prompt"] == [["type": "text", "text": .string(triagePrompt.text)]])

        let info = try #require(await backend.agentInfo())
        #expect(info.name == "Codex")
        #expect(info.version == "0.9.0")
        #expect(info.authMethods == ["chatgpt", "openai-api-key"])
    }

    @Test func sessionsShareOneAgentProcess() async throws {
        let transports = Counter()
        let agent = ScriptedAgent()
        let backend = ACPBackend(kind: .codexACP, workingDirectory: "/tmp") {
            transports.increment()
            return agent
        }
        _ = try await backend.startSession()
        _ = try await backend.startSession()
        #expect(transports.value == 1)
        #expect(agent.received(method: "initialize").count == 1)
        #expect(agent.received(method: "session/new").count == 2)

        await backend.shutdown()
        #expect(agent.isClosed)
    }

    @Test func cancelEndsThePromptAsCancelled() async throws {
        let agent = ScriptedAgent { message, agent in
            switch message["method"]?.stringValue {
            case "session/prompt":
                agent.promptID = message["id"]
                return [ScriptedAgent.chunk("partial")]
            case "session/cancel":
                return [ScriptedAgent.result(agent.promptID, ["stopReason": "cancelled"])]
            default:
                return ScriptedAgent.standard(message, agent)
            }
        }
        let session = try await backend(agent).startSession()
        let prompt = triagePrompt
        let running = Task { try await session.prompt(prompt) }
        try await waitUntil { agent.promptID != nil }
        await session.cancel()

        await #expect(throws: AgentError.cancelled) {
            _ = try await running.value
        }
        #expect(agent.received(method: "session/cancel").first?["params"] == ["sessionId": "session-1"])
    }

    @Test func cancellingTheTaskSendsSessionCancel() async throws {
        let agent = ScriptedAgent { message, agent in
            switch message["method"]?.stringValue {
            case "session/prompt":
                agent.promptID = message["id"]
                return []
            case "session/cancel":
                return [ScriptedAgent.result(agent.promptID, ["stopReason": "cancelled"])]
            default:
                return ScriptedAgent.standard(message, agent)
            }
        }
        let session = try await backend(agent).startSession()
        let prompt = triagePrompt
        let running = Task { try await session.prompt(prompt) }
        try await waitUntil { agent.promptID != nil }
        running.cancel()

        await #expect(throws: AgentError.cancelled) {
            _ = try await running.value
        }
        #expect(agent.received(method: "session/cancel").count == 1)
    }

    @Test func permissionRequestsAreRejectedAndFileAccessIsRefused() async throws {
        let agent = ScriptedAgent { message, agent in
            if message["method"]?.stringValue == "session/prompt" {
                agent.promptID = message["id"]
                return [
                    [
                        "jsonrpc": "2.0", "id": "perm-1", "method": "session/request_permission",
                        "params": [
                            "sessionId": "session-1",
                            "toolCall": ["toolCallId": "call-1", "title": "rm -rf build"],
                            "options": [
                                ["optionId": "yes", "name": "Allow", "kind": "allow_once"],
                                ["optionId": "never", "name": "Never", "kind": "reject_always"],
                                ["optionId": "no", "name": "Reject", "kind": "reject_once"],
                            ],
                        ],
                    ],
                    [
                        "jsonrpc": "2.0", "id": 77, "method": "fs/write_text_file",
                        "params": ["sessionId": "session-1", "path": "/tmp/x", "content": "y"],
                    ],
                ]
            }
            if message["id"] == 77 {
                return [
                    ScriptedAgent.chunk("{}"),
                    ScriptedAgent.result(agent.promptID, ["stopReason": "end_turn"]),
                ]
            }
            return ScriptedAgent.standard(message, agent)
        }
        let reply = try await backend(agent).startSession().prompt(triagePrompt)
        #expect(reply.structured == [:])

        let answers = agent.received.filter { $0["method"] == nil }
        #expect(answers.first { $0["id"] == "perm-1" }?["result"]
            == ["outcome": ["outcome": "selected", "optionId": "no"]])
        #expect(answers.first { $0["id"] == 77 }?["error"]?["code"] == -32601)
    }

    @Test func permissionWithoutARejectOptionIsCancelled() async throws {
        let agent = ScriptedAgent { message, agent in
            if message["method"]?.stringValue == "session/prompt" {
                agent.promptID = message["id"]
                return [[
                    "jsonrpc": "2.0", "id": 5, "method": "session/request_permission",
                    "params": [
                        "sessionId": "session-1",
                        "options": [["optionId": "ok", "kind": "allow_once"]],
                    ],
                ]]
            }
            if message["id"] == 5 {
                return [
                    ScriptedAgent.chunk("{}"),
                    ScriptedAgent.result(agent.promptID, ["stopReason": "end_turn"]),
                ]
            }
            return ScriptedAgent.standard(message, agent)
        }
        _ = try await backend(agent).startSession().prompt(triagePrompt)
        #expect(agent.received.first { $0["id"] == 5 && $0["method"] == nil }?["result"]
            == ["outcome": ["outcome": "cancelled"]])
    }

    @Test func authenticationRequiredReadsAsASignInHint() async throws {
        let agent = ScriptedAgent { message, agent in
            if message["method"]?.stringValue == "session/new" {
                return [ScriptedAgent.error(message["id"], code: -32000, message: "Authentication required")]
            }
            return ScriptedAgent.standard(message, agent)
        }
        let error = await #expect(throws: AgentError.self) {
            _ = try await backend(agent).startSession()
        }
        #expect(error == .authenticationRequired(message: "Authentication required"))
        #expect(error?.localizedDescription.contains("codex login") == true)
    }

    @Test func anotherProtocolVersionIsRefused() async throws {
        let agent = ScriptedAgent { message, agent in
            if message["method"]?.stringValue == "initialize" {
                return [ScriptedAgent.result(message["id"], ["protocolVersion": 2])]
            }
            return ScriptedAgent.standard(message, agent)
        }
        await #expect(throws: AgentError.unsupportedProtocolVersion(2)) {
            _ = try await backend(agent).startSession()
        }
        #expect(agent.isClosed)
    }

    @Test func anAgentThatDiesFailsThePromptWithItsOutput() async throws {
        let agent = ScriptedAgent { message, agent in
            if message["method"]?.stringValue == "session/prompt" {
                agent.promptID = message["id"]
                return []
            }
            return ScriptedAgent.standard(message, agent)
        }
        let backend = backend(agent)
        let session = try await backend.startSession()
        let prompt = triagePrompt
        let running = Task { try await session.prompt(prompt) }
        try await waitUntil { agent.promptID != nil }
        agent.crash(stderr: "panic: model overloaded")

        let error = await #expect(throws: AgentError.self) {
            _ = try await running.value
        }
        #expect(error == .agentExited(status: 1, stderr: "panic: model overloaded"))
        #expect(error?
            .localizedDescription ==
            "The agent stopped unexpectedly (exit status 1): panic: model overloaded")
    }

    @Test func aSilentAgentTimesOut() async throws {
        let agent = ScriptedAgent { message, agent in
            if message["method"]?.stringValue == "session/prompt" {
                return []
            }
            return ScriptedAgent.standard(message, agent)
        }
        let session = try await backend(agent, promptTimeout: .seconds(1)).startSession()
        await #expect(throws: AgentError.timedOut(seconds: 1)) {
            _ = try await session.prompt(triagePrompt)
        }
        #expect(agent.received(method: "session/cancel").count == 1)
    }

    @Test func strayOutputLinesAreIgnored() async throws {
        let agent = ScriptedAgent { message, agent in
            var replies = ScriptedAgent.standard(message, agent)
            replies.insert("not json-rpc", at: 0)
            return replies
        }
        let reply = try await backend(agent).startSession().prompt(triagePrompt)
        #expect(reply.structured?["priority"] == "urgent")
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.withLock { count }
    }

    func increment() {
        lock.withLock { count += 1 }
    }
}

/// Polls `condition` for up to five seconds. macOS CI runs tests slowly, so
/// the deadline is generous.
func waitUntil(_ condition: @Sendable () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("Timed out waiting for a condition")
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}
