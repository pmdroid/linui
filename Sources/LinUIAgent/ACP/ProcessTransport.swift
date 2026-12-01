#if os(macOS) || os(Linux)
    import Foundation
    #if canImport(Glibc)
        import Glibc
    #endif

    /// Runs an ACP agent as a child process and talks to it over stdin and
    /// stdout. What it prints on stderr is kept (the last few kilobytes) for
    /// the error shown when it exits.
    ///
    /// iOS can't spawn processes, so this exists on macOS (and Linux, for tests).
    public final class ProcessTransport: ACPTransport, @unchecked Sendable {
        public let executablePath: String
        public let arguments: [String]
        public let environment: [String: String]
        public let workingDirectory: String?

        private static let stderrLimit = 4096
        /// How long the agent gets to exit after stdin closes before it is terminated.
        private static let exitGrace: TimeInterval = 2

        private let lock = NSLock()
        private var process: Process?
        private var input: FileHandle?
        private var continuation: AsyncThrowingStream<Data, any Error>.Continuation?
        private var lineBuffer = Data()
        private var stderrTail = Data()
        private var isClosing = false
        private var stdoutEnded = false
        private var stderrEnded = false
        private var exitStatus: Int32?

        public init(
            executablePath: String,
            arguments: [String] = [],
            environment: [String: String] = ProcessInfo.processInfo.environment,
            workingDirectory: String? = nil
        ) {
            self.executablePath = executablePath
            self.arguments = arguments
            self.environment = environment
            self.workingDirectory = workingDirectory
        }

        deinit {
            close()
        }

        public func open() throws -> AsyncThrowingStream<Data, any Error> {
            let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.environment = environment
            if let workingDirectory {
                process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
            }
            let stdin = Pipe()
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = stderr
            Self.ignoreBrokenPipe(on: stdin.fileHandleForWriting)

            lock.withLock {
                self.process = process
                input = stdin.fileHandleForWriting
                self.continuation = continuation
            }
            stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                }
                self?.receive(data)
            }
            stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                }
                self?.receiveError(data)
            }
            process.terminationHandler = { [weak self] process in
                self?.terminated(status: process.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                lock.withLock {
                    self.process = nil
                    input = nil
                    self.continuation = nil
                }
                throw AgentError.launchFailed(path: executablePath, reason: error.localizedDescription)
            }
            return stream
        }

        public func send(_ line: Data) throws {
            let handle = lock.withLock { isClosing ? nil : input }
            guard let handle else {
                throw AgentError.shutDown
            }
            var message = line
            message.append(0x0A)
            do {
                try handle.write(contentsOf: message)
            } catch {
                throw AgentError.agentExited(status: lock.withLock { exitStatus }, stderr: stderrText())
            }
        }

        public func close() {
            let running = lock.withLock { () -> Running? in
                guard !isClosing else {
                    return nil
                }
                isClosing = true
                defer {
                    input = nil
                    continuation = nil
                }
                return Running(process: process, input: input, continuation: continuation)
            }
            guard let running else {
                return
            }
            running.continuation?.finish()
            try? running.input?.close()
            guard let process = running.process, process.isRunning else {
                return
            }
            let child = ChildProcess(process: process)
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.exitGrace) {
                if child.process.isRunning {
                    child.process.terminate()
                }
            }
        }

        // MARK: - Output

        private typealias Continuation = AsyncThrowingStream<Data, any Error>.Continuation

        /// Carries the process into the grace-period timer. `Process` is
        /// thread-safe for `isRunning` and `terminate()`.
        private final class ChildProcess: @unchecked Sendable {
            let process: Process

            init(process: Process) {
                self.process = process
            }
        }

        private struct Running {
            var process: Process?
            var input: FileHandle?
            var continuation: Continuation?
        }

        private func receive(_ data: Data) {
            let (lines, continuation) = lock.withLock { () -> ([Data], Continuation?) in
                guard !data.isEmpty else {
                    stdoutEnded = true
                    var lines: [Data] = []
                    if !lineBuffer.isEmpty {
                        lines.append(lineBuffer)
                        lineBuffer = Data()
                    }
                    return (lines, continuation)
                }
                lineBuffer.append(data)
                var lines: [Data] = []
                while let newline = lineBuffer.firstIndex(of: 0x0A) {
                    var line = lineBuffer[lineBuffer.startIndex ..< newline]
                    if line.last == 0x0D {
                        line = line.dropLast()
                    }
                    if !line.isEmpty {
                        lines.append(Data(line))
                    }
                    lineBuffer.removeSubrange(lineBuffer.startIndex ... newline)
                }
                return (lines, continuation)
            }
            for line in lines {
                continuation?.yield(line)
            }
            if data.isEmpty {
                finishIfExited()
            }
        }

        private func receiveError(_ data: Data) {
            guard !data.isEmpty else {
                lock.withLock { stderrEnded = true }
                finishIfExited()
                return
            }
            lock.withLock {
                stderrTail.append(data)
                if stderrTail.count > Self.stderrLimit {
                    stderrTail = Data(stderrTail.suffix(Self.stderrLimit))
                }
            }
        }

        private func stderrText() -> String {
            String(bytes: lock.withLock { stderrTail }, encoding: .utf8) ?? ""
        }

        private func terminated(status: Int32) {
            lock.withLock { exitStatus = status }
            finishIfExited()
            // A grandchild can keep the pipes open after the agent exits; don't wait for it.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.finish()
            }
        }

        private func finishIfExited() {
            let done = lock.withLock { stdoutEnded && stderrEnded && exitStatus != nil }
            if done {
                finish()
            }
        }

        /// Ends the stream once: with `agentExited`, unless LinUI closed it.
        private func finish() {
            let (continuation, closing) = lock.withLock { () -> (Continuation?, Bool) in
                defer { self.continuation = nil }
                return (self.continuation, isClosing)
            }
            let status = lock.withLock { exitStatus }
            guard let continuation else {
                return
            }
            if closing {
                continuation.finish()
            } else {
                continuation.finish(throwing: AgentError.agentExited(status: status, stderr: stderrText()))
            }
        }

        /// Writing to an agent that already exited must fail with an error
        /// instead of killing LinUI with SIGPIPE.
        private static func ignoreBrokenPipe(on handle: FileHandle) {
            #if os(macOS)
                _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
            #else
                _ = signal(SIGPIPE, SIG_IGN)
            #endif
        }
    }
#endif
