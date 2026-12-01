import Foundation
@testable import LinUIAgent

/// An in-memory ACP agent. Each message LinUI sends goes to `script`, which
/// returns the messages the agent writes back. Later messages (after a
/// cancel, say) go out through `emit`.
final class ScriptedAgent: ACPTransport, @unchecked Sendable {
    typealias Script = @Sendable (_ message: JSONValue, _ agent: ScriptedAgent) -> [JSONValue]

    private let lock = NSLock()
    private let script: Script
    private var continuation: AsyncThrowingStream<Data, any Error>.Continuation?
    private var messages: [JSONValue] = []
    private var closed = false
    /// The id of the `session/prompt` request in flight, for scripts that
    /// answer it later.
    private var heldPromptID: JSONValue?

    init(script: @escaping Script = ScriptedAgent.standard) {
        self.script = script
    }

    /// Everything LinUI sent, in order.
    var received: [JSONValue] {
        lock.withLock { messages }
    }

    var isClosed: Bool {
        lock.withLock { closed }
    }

    var promptID: JSONValue? {
        get { lock.withLock { heldPromptID } }
        set { lock.withLock { heldPromptID = newValue } }
    }

    func received(method: String) -> [JSONValue] {
        received.filter { $0["method"]?.stringValue == method }
    }

    func open() throws -> AsyncThrowingStream<Data, any Error> {
        let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        lock.withLock { self.continuation = continuation }
        return stream
    }

    func send(_ line: Data) throws {
        let message = try JSONValue(data: line)
        let isOpen = lock.withLock { () -> Bool in
            messages.append(message)
            return !closed
        }
        guard isOpen else {
            throw AgentError.shutDown
        }
        emit(script(message, self))
    }

    func close() {
        let continuation = lock.withLock { () -> AsyncThrowingStream<Data, any Error>.Continuation? in
            closed = true
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.finish()
    }

    func emit(_ outgoing: [JSONValue]) {
        let continuation = lock.withLock { self.continuation }
        for message in outgoing {
            if let data = try? message.encoded() {
                continuation?.yield(data)
            }
        }
    }

    /// The agent process dying.
    func crash(stderr: String) {
        let continuation = lock.withLock { () -> AsyncThrowingStream<Data, any Error>.Continuation? in
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.finish(throwing: AgentError.agentExited(status: 1, stderr: stderr))
    }

    // MARK: - Messages

    static func result(_ id: JSONValue?, _ result: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "id": id ?? nil, "result": result]
    }

    static func error(_ id: JSONValue?, code: Int, message: String) -> JSONValue {
        [
            "jsonrpc": "2.0",
            "id": id ?? nil,
            "error": ["code": .number(Double(code)), "message": .string(message)],
        ]
    }

    static func chunk(_ text: String, session: String = "session-1") -> JSONValue {
        [
            "jsonrpc": "2.0",
            "method": "session/update",
            "params": [
                "sessionId": .string(session),
                "update": [
                    "sessionUpdate": "agent_message_chunk",
                    "content": ["type": "text", "text": .string(text)],
                ],
            ],
        ]
    }

    static let initializeResult: JSONValue = [
        "protocolVersion": 1,
        "agentCapabilities": ["loadSession": false],
        "agentInfo": ["name": "codex-acp", "title": "Codex", "version": "0.9.0"],
        "authMethods": [["id": "chatgpt", "name": "ChatGPT"], ["id": "openai-api-key", "name": "API key"]],
    ]

    /// initialize → session/new → session/prompt answering with two chunks
    /// of JSON, and a thought chunk that isn't part of the answer.
    static let standard: Script = { message, _ in
        let id = message["id"]
        switch message["method"]?.stringValue {
        case "initialize":
            return [result(id, initializeResult)]
        case "session/new":
            return [result(id, ["sessionId": "session-1"])]
        case "session/prompt":
            let thought: JSONValue = [
                "jsonrpc": "2.0",
                "method": "session/update",
                "params": [
                    "sessionId": "session-1",
                    "update": [
                        "sessionUpdate": "agent_thought_chunk",
                        "content": ["type": "text", "text": "hmm"],
                    ],
                ],
            ]
            return [
                thought,
                chunk(#"{"priority": "urgent", "#),
                chunk(#""summary": "Atlas Sync review"}"#),
                result(id, ["stopReason": "end_turn"]),
            ]
        default:
            return []
        }
    }
}
