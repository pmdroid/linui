#if os(macOS) || os(Linux)
    import Foundation
    @testable import LinUIAgent
    import Testing

    /// The ACP client against a real child process: a POSIX shell script that
    /// speaks just enough ACP over stdin and stdout. LinUI encodes requests with
    /// sorted keys, so every request line starts with `{"id":<n>,`.
    struct StdioAgentTests {
        private static let stubAgent = #"""
        #!/bin/sh
        result() { printf '{"jsonrpc":"2.0","id":%s,"result":%s}\n' "$id" "$1"; }
        chunk() {
          update='{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"'"$1"'"}}'
          printf '{"jsonrpc":"2.0","method":"session/update","params":%s}\n' \
            '{"sessionId":"stub-session","update":'"$update"'}'
        }
        echo "stub agent starting" >&2
        while IFS= read -r line; do
          id=$(printf '%s\n' "$line" | sed -n 's/^{"id":\([0-9][0-9]*\),.*/\1/p')
          case "$line" in
            *'"method":"initialize"'*)
              result '{"protocolVersion":1,"agentInfo":{"name":"stub","version":"0.0.1"},"authMethods":[]}' ;;
            *'"method":"session/new"'*)
              result '{"sessionId":"stub-session"}' ;;
            *'"method":"session/prompt"'*)
              chunk '{\"priority\":'
              chunk '\"soon\",\"cwd\":\"'"$(pwd)"'\"}'
              result '{"stopReason":"end_turn"}' ;;
          esac
        done
        """#

        private static let crashingAgent = #"""
        #!/bin/sh
        echo "error: codex is not signed in" >&2
        exit 3
        """#

        @Test func talksToAStubAgentOverStdio() async throws {
            let folder = try Self.scratchFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let agentPath = try Self.write(Self.stubAgent, named: "codex-acp", in: folder)
            let workingDirectory = folder.appendingPathComponent("work").path
            try FileManager.default.createDirectory(
                atPath: workingDirectory,
                withIntermediateDirectories: true
            )

            let backend = ACPBackend.localProcess(
                kind: .codexACP,
                command: agentPath,
                arguments: ["--flag"],
                locator: AgentBinaryLocator(
                    environment: ["PATH": "/usr/bin:/bin"],
                    homeDirectory: folder.path
                ),
                workingDirectory: workingDirectory
            )
            let session = try await backend.startSession()
            #expect(session.id == "stub-session")
            let reply = try await session.prompt(AgentPrompt(
                instructions: "Triage.",
                context: [AgentContextItem(title: "Notification", body: "Line one\nLine \"two\"")],
                outputSchema: ["type": "object"]
            ))
            #expect(reply.structured?["priority"] == "soon")
            // The agent runs in the session's working directory, not LinUI's.
            let cwd = try #require(reply.structured?["cwd"]?.stringValue)
            #expect(URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path
                == URL(fileURLWithPath: workingDirectory).resolvingSymlinksInPath().path)
            #expect(await backend.agentInfo()?.name == "stub")

            // A second prompt reuses the same process.
            let again = try await backend.startSession().prompt(AgentPrompt(instructions: "Again"))
            #expect(again.text.hasPrefix(#"{"priority":"soon""#))
            await backend.shutdown()
        }

        @Test func aMissingBinaryFailsWithASetupHint() async throws {
            let folder = try Self.scratchFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let locator = AgentBinaryLocator(environment: ["PATH": folder.path], homeDirectory: folder.path)
            let backend = ACPBackend.localProcess(
                kind: .codexACP,
                command: "codex-acp",
                arguments: [],
                locator: locator,
                workingDirectory: folder.path
            )
            let error = await #expect(throws: AgentError.self) {
                _ = try await backend.startSession()
            }
            guard case let .binaryNotFound(lookup) = error else {
                Issue.record("Expected binaryNotFound, got \(String(describing: error))")
                return
            }
            #expect(lookup.status == .notFound)
            #expect(lookup.searched.first == folder.path)
            let message = try #require(error?.localizedDescription)
            #expect(message.hasPrefix("LinUI couldn't find codex-acp in PATH or the usual install folders."))
            #expect(message.contains("npm install -g @agentclientprotocol/codex-acp"))
            #expect(message.hasSuffix("Everything else in LinUI works without it."))
        }

        @Test func aMissingPathFailsReadably() async throws {
            let backend = ACPBackend.localProcess(
                kind: .codexACP,
                command: "/nonexistent/bin/codex-acp",
                arguments: [],
                workingDirectory: NSTemporaryDirectory()
            )
            let error = await #expect(throws: AgentError.self) {
                _ = try await backend.startSession()
            }
            #expect(error?.localizedDescription
                .hasPrefix("There is no agent at /nonexistent/bin/codex-acp.") == true)
        }

        @Test func anAgentThatExitsReportsItsStderr() async throws {
            let folder = try Self.scratchFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let agentPath = try Self.write(Self.crashingAgent, named: "codex-acp", in: folder)
            let backend = ACPBackend.localProcess(
                kind: .codexACP,
                command: agentPath,
                arguments: [],
                workingDirectory: folder.path
            )
            let error = await #expect(throws: AgentError.self) {
                _ = try await backend.startSession()
            }
            #expect(error?.localizedDescription.contains("error: codex is not signed in") == true)
        }

        @Test func aNonExecutableFileIsReported() throws {
            let folder = try Self.scratchFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let path = folder.appendingPathComponent("codex-acp").path
            try Data("not a program".utf8).write(to: URL(fileURLWithPath: path))
            let lookup = AgentBinaryLocator(environment: [:], homeDirectory: folder.path).locate(path)
            #expect(lookup.status == .notExecutable(path))
            #expect(lookup.problem?.contains("isn't an executable file") == true)
        }

        @Test func aFolderIsNotAnAgent() throws {
            let folder = try Self.scratchFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let named = folder.appendingPathComponent("codex-acp", isDirectory: true)
            try FileManager.default.createDirectory(at: named, withIntermediateDirectories: true)
            let locator = AgentBinaryLocator(environment: ["PATH": folder.path], homeDirectory: folder.path)
            #expect(locator.locate("codex-acp").status == .notFound)
            #expect(locator.locate(named.path).status == .notFound)
        }

        private static func scratchFolder() throws -> URL {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("LinUIAgentTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }

        private static func write(_ script: String, named name: String, in folder: URL) throws -> String {
            let url = folder.appendingPathComponent(name)
            try Data(script.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url.path
        }
    }
#endif
