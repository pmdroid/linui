import Foundation

/// An `AgentBackend` that talks ACP to an agent, through whatever transport
/// `makeTransport` returns. The agent starts on the first `startSession` and
/// is restarted by the next one if it exits.
public actor ACPBackend: AgentBackend {
    public nonisolated let kind: AgentBackendKind
    /// The agent's working directory for new sessions (an absolute path).
    public nonisolated let workingDirectory: String

    private let makeTransport: @Sendable () throws -> any ACPTransport
    private let requestTimeout: Duration
    private let promptTimeout: Duration
    private var client: ACPClient?

    public init(
        kind: AgentBackendKind,
        workingDirectory: String,
        requestTimeout: Duration = .seconds(60),
        promptTimeout: Duration = .seconds(300),
        makeTransport: @escaping @Sendable () throws -> any ACPTransport
    ) {
        self.kind = kind
        self.workingDirectory = workingDirectory
        self.requestTimeout = requestTimeout
        self.promptTimeout = promptTimeout
        self.makeTransport = makeTransport
    }

    public func startSession() async throws -> any AgentSession {
        let client = try await connectedClient()
        let id = try await client.newSession(workingDirectory: workingDirectory)
        return ACPSession(id: id, client: client)
    }

    public func shutdown() async {
        await client?.shutdown()
        client = nil
    }

    /// What the running agent reported about itself, if it is running.
    public func agentInfo() async -> ACPClient.AgentInfo? {
        await client?.agentInfo
    }

    private func connectedClient() async throws -> ACPClient {
        if let client, await !client.isClosed {
            return client
        }
        let client = try ACPClient(
            transport: makeTransport(),
            requestTimeout: requestTimeout,
            promptTimeout: promptTimeout
        )
        self.client = client
        do {
            try await client.start()
        } catch {
            await client.shutdown()
            self.client = nil
            throw error
        }
        return client
    }
}

/// One ACP session.
struct ACPSession: AgentSession {
    let id: String
    let client: ACPClient

    func prompt(_ prompt: AgentPrompt) async throws -> AgentReply {
        try await client.prompt(sessionID: id, prompt)
    }

    func prompt(
        _ prompt: AgentPrompt,
        onText: @escaping @Sendable (String) -> Void
    ) async throws -> AgentReply {
        try await client.prompt(sessionID: id, prompt, onText: onText)
    }

    func prompt(
        _ prompt: AgentPrompt,
        events: @escaping @Sendable (AgentSessionEvent) -> Void
    ) async throws -> AgentReply {
        try await client.prompt(sessionID: id, prompt, onEvent: events)
    }

    func cancel() async {
        await client.cancel(sessionID: id)
    }
}

#if os(macOS) || os(Linux)
    public extension ACPBackend {
        /// The agent as a child process: `command` (a path, or a name looked
        /// up by `locator`) with `arguments`. A missing binary fails
        /// `startSession` with `AgentError.binaryNotFound`.
        static func localProcess(
            kind: AgentBackendKind,
            command: String,
            arguments: [String],
            locator: AgentBinaryLocator = AgentBinaryLocator(),
            environment: [String: String] = ProcessInfo.processInfo.environment,
            workingDirectory: String = ACPBackend.defaultWorkingDirectory()
        ) -> ACPBackend {
            ACPBackend(kind: kind, workingDirectory: workingDirectory) {
                let lookup = locator.locate(command, installHint: kind.installHint)
                guard let path = lookup.path else {
                    throw AgentError.binaryNotFound(lookup)
                }
                var childEnvironment = environment.merging(kind.processEnvironment) { current, _ in current }
                childEnvironment["PATH"] = locator.childPath(forBinaryAt: path)
                return ProcessTransport(
                    executablePath: path,
                    arguments: arguments,
                    environment: childEnvironment,
                    workingDirectory: workingDirectory
                )
            }
        }

        /// An empty folder under the temporary directory, so the agent
        /// doesn't start inside the user's files.
        static func defaultWorkingDirectory(fileManager: FileManager = .default) -> String {
            let directory = fileManager.temporaryDirectory.appendingPathComponent(
                "LinUI-Agent",
                isDirectory: true
            )
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory.standardizedFileURL.path
        }
    }
#endif
