import Foundation

/// The client side of the Agent Client Protocol (ACP) version 1, over any
/// `ACPTransport`: `initialize`, `session/new`, `session/prompt` and
/// `session/cancel`. See https://agentclientprotocol.com.
///
/// LinUI only asks questions. It advertises no file system or terminal
/// capability, answers `fs/*` and `terminal/*` requests with "method not
/// found", and rejects every `session/request_permission`, so the agent can't
/// change anything through LinUI.
///
/// While a prompt runs, its session's updates go to the prompt's `onEvent`
/// as `AgentSessionEvent`s: reply and thought chunks, tool calls and their
/// results, plans, usage, and the permission requests it refused.
public actor ACPClient {
    public static let protocolVersion = 1

    /// The agent's `initialize` answer.
    public struct AgentInfo: Equatable, Sendable {
        public var protocolVersion: Int
        public var name: String?
        public var version: String?
        /// Ids of the advertised `authMethods`.
        public var authMethods: [String]
    }

    public private(set) var agentInfo: AgentInfo?
    /// Set once the connection ended; every later request fails with it.
    public private(set) var closedError: AgentError?

    private let transport: any ACPTransport
    private let clientVersion: String
    private let requestTimeout: Duration
    private let promptTimeout: Duration
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, any Error>] = [:]
    /// Agent text per session, while a prompt on it is running.
    private var transcripts: [String: String] = [:]
    /// Who hears each event, per session, while a prompt runs.
    private var listeners: [String: @Sendable (AgentSessionEvent) -> Void] = [:]
    private var readTask: Task<Void, Never>?
    private var isStarted = false

    /// - Parameters:
    ///   - requestTimeout: for `initialize` and `session/new`.
    ///   - promptTimeout: for one prompt turn; the turn is cancelled after it.
    public init(
        transport: any ACPTransport,
        clientVersion: String = "1.0",
        requestTimeout: Duration = .seconds(60),
        promptTimeout: Duration = .seconds(300)
    ) {
        self.transport = transport
        self.clientVersion = clientVersion
        self.requestTimeout = requestTimeout
        self.promptTimeout = promptTimeout
    }

    public var isClosed: Bool {
        closedError != nil
    }

    /// Starts the agent and runs `initialize`. Throws when the agent can't be
    /// started or speaks another protocol version.
    @discardableResult
    public func start() async throws -> AgentInfo {
        if let agentInfo {
            return agentInfo
        }
        if let closedError {
            throw closedError
        }
        if !isStarted {
            isStarted = true
            let lines = try transport.open()
            readTask = Task { [weak self] in
                await self?.read(lines)
            }
        }
        let result = try await request("initialize", params: [
            "protocolVersion": .number(Double(Self.protocolVersion)),
            "clientCapabilities": [
                "fs": ["readTextFile": false, "writeTextFile": false],
                "terminal": false,
            ],
            "clientInfo": ["name": "linui", "title": "LinUI", "version": .string(clientVersion)],
        ], timeout: requestTimeout)
        guard let version = result["protocolVersion"]?.intValue else {
            throw AgentError.protocolViolation("initialize returned no protocolVersion")
        }
        guard version == Self.protocolVersion else {
            shutdown(with: .unsupportedProtocolVersion(version))
            throw AgentError.unsupportedProtocolVersion(version)
        }
        let info = AgentInfo(
            protocolVersion: version,
            name: result["agentInfo"]?["title"]?.stringValue ?? result["agentInfo"]?["name"]?.stringValue,
            version: result["agentInfo"]?["version"]?.stringValue,
            authMethods: result["authMethods"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? []
        )
        agentInfo = info
        return info
    }

    /// `session/new` in `workingDirectory` (an absolute path) without MCP
    /// servers. Returns the session id.
    public func newSession(workingDirectory: String) async throws -> String {
        try await start()
        let result = try await request("session/new", params: [
            "cwd": .string(workingDirectory),
            "mcpServers": [],
        ], timeout: requestTimeout)
        guard let sessionID = result["sessionId"]?.stringValue, !sessionID.isEmpty else {
            throw AgentError.protocolViolation("session/new returned no sessionId")
        }
        return sessionID
    }

    /// `session/prompt`: sends `prompt` as one text block and collects the
    /// agent's message chunks until the turn ends, passing each to `onText`
    /// as it arrives, and every session update to `onEvent`. Cancelling the
    /// calling task sends `session/cancel`.
    public func prompt(
        sessionID: String,
        _ prompt: AgentPrompt,
        onText: (@Sendable (String) -> Void)? = nil,
        onEvent: (@Sendable (AgentSessionEvent) -> Void)? = nil
    ) async throws -> AgentReply {
        guard !Task.isCancelled else {
            throw AgentError.cancelled
        }
        guard transcripts[sessionID] == nil else {
            throw AgentError.protocolViolation("a prompt is already running in session \(sessionID)")
        }
        transcripts[sessionID] = ""
        listeners[sessionID] = { event in
            if case let .message(text) = event {
                onText?(text)
            }
            onEvent?(event)
        }
        defer {
            transcripts[sessionID] = nil
            listeners[sessionID] = nil
        }
        let params: JSONValue = [
            "sessionId": .string(sessionID),
            "prompt": [["type": "text", "text": .string(prompt.text)]],
        ]
        let result: JSONValue
        do {
            result = try await withTaskCancellationHandler {
                try await request("session/prompt", params: params, timeout: promptTimeout)
            } onCancel: {
                Task { await self.cancel(sessionID: sessionID) }
            }
        } catch let AgentError.timedOut(seconds) {
            cancel(sessionID: sessionID)
            throw AgentError.timedOut(seconds: seconds)
        }
        let text = transcripts[sessionID] ?? ""
        if let usage = ACPSessionUpdates.promptUsage(result) {
            listeners[sessionID]?(.usage(usage))
        }
        guard let rawReason = result["stopReason"]?.stringValue,
              let stopReason = AgentStopReason(rawValue: rawReason)
        else {
            throw AgentError.protocolViolation("session/prompt returned no known stopReason")
        }
        if stopReason == .cancelled || Task.isCancelled {
            throw AgentError.cancelled
        }
        return try AgentReply.answering(prompt, text: text, stopReason: stopReason)
    }

    /// `session/cancel`. The running prompt then ends with `cancelled`.
    public func cancel(sessionID: String) {
        guard closedError == nil else {
            return
        }
        try? send(JSONRPCMessage.encodeNotification(
            method: "session/cancel",
            params: ["sessionId": .string(sessionID)]
        ))
    }

    /// Stops the agent; requests still waiting fail with `.shutDown`.
    public func shutdown() {
        shutdown(with: .shutDown)
    }

    // MARK: - Requests

    private func request(
        _ method: String,
        params: JSONValue,
        timeout: Duration
    ) async throws -> JSONValue {
        if let closedError {
            throw closedError
        }
        let id = nextID
        nextID += 1
        let message = try JSONRPCMessage.encodeRequest(id: id, method: method, params: params)
        let timer = Task { [weak self] in
            try await Task.sleep(for: timeout)
            await self?.fail(id: id, with: .timedOut(seconds: Int(timeout.components.seconds)))
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                try send(message)
            } catch AgentError.agentExited {
                // The agent is gone. Its output stream ends next, with the
                // exit status and stderr, and fails this request with them.
            } catch {
                pending[id] = nil
                continuation.resume(throwing: error)
            }
        }
    }

    private func send(_ line: Data) throws {
        do {
            try transport.send(line)
        } catch let error as AgentError {
            throw error
        } catch {
            throw closedError ?? AgentError.agentExited(status: nil, stderr: error.localizedDescription)
        }
    }

    private func fail(id: Int, with error: AgentError) {
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }

    private func shutdown(with error: AgentError) {
        guard closedError == nil else {
            return
        }
        closedError = error
        for continuation in pending.values {
            continuation.resume(throwing: error)
        }
        pending = [:]
        readTask?.cancel()
        transport.close()
    }

    // MARK: - Incoming

    private func read(_ lines: AsyncThrowingStream<Data, any Error>) async {
        do {
            for try await line in lines {
                handle(line)
            }
            shutdown(with: closedError ?? .agentExited(status: nil, stderr: ""))
        } catch let error as AgentError {
            shutdown(with: error)
        } catch {
            shutdown(with: .agentExited(status: nil, stderr: error.localizedDescription))
        }
    }

    private func handle(_ line: Data) {
        let message: JSONRPCMessage
        do {
            message = try JSONRPCMessage(line: line)
        } catch {
            // Agents log to stderr, but a stray line on stdout shouldn't end the session.
            return
        }
        switch message {
        case let .response(id, result):
            guard let intID = id.intValue, let continuation = pending.removeValue(forKey: intID) else {
                return
            }
            switch result {
            case let .success(value):
                continuation.resume(returning: value)
            case let .failure(error):
                continuation.resume(throwing: error.agentError)
            }
        case let .notification(method, params):
            if method == "session/update" {
                receiveUpdate(params)
            }
        case let .request(id, method, params):
            let result = answer(method: method, params: params)
            try? send(JSONRPCMessage.encodeResponse(id: id, result: result))
        }
    }

    /// Keeps every update of a running prompt: the reply text for the
    /// answer, and each event for the prompt's listener.
    private func receiveUpdate(_ params: JSONValue) {
        guard let sessionID = params["sessionId"]?.stringValue,
              let transcript = transcripts[sessionID],
              let update = params["update"],
              let event = ACPSessionUpdates.event(from: update)
        else {
            return
        }
        if case let .message(text) = event {
            transcripts[sessionID] = transcript + text
        }
        listeners[sessionID]?(event)
    }

    /// Answers a request from the agent. Permission is always refused, and
    /// the refusal is reported to the session's listener.
    private func answer(method: String, params: JSONValue) -> Result<JSONValue, JSONRPCError> {
        guard method == "session/request_permission" else {
            return .failure(.methodNotFound(method))
        }
        let options = params["options"]?.arrayValue ?? []
        let reject = ["reject_once", "reject_always"].lazy.compactMap { kind in
            options.first { $0["kind"]?.stringValue == kind }?["optionId"]
        }.first
        if let sessionID = params["sessionId"]?.stringValue, let listener = listeners[sessionID] {
            listener(.permissionRequest(ACPSessionUpdates.permissionRequest(params, answer: reject)))
        }
        if let reject {
            return .success(["outcome": ["outcome": "selected", "optionId": reject]])
        }
        return .success(["outcome": ["outcome": "cancelled"]])
    }
}
