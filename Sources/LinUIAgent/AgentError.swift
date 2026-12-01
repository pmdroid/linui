import Foundation

/// Why an agent couldn't answer. Every case reads as a sentence, so the UI
/// can show `localizedDescription` as is.
public enum AgentError: Error, Equatable, Sendable {
    /// The configured binary doesn't exist or isn't executable.
    case binaryNotFound(BinaryLookup)
    /// The binary exists but couldn't be started.
    case launchFailed(path: String, reason: String)
    /// The agent process ended. `stderr` is the end of what it printed.
    case agentExited(status: Int32?, stderr: String)
    /// The agent sent something that isn't ACP, or an answer LinUI didn't expect.
    case protocolViolation(String)
    /// The agent speaks a different ACP version.
    case unsupportedProtocolVersion(Int)
    /// The agent needs a sign-in first (ACP error -32000).
    case authenticationRequired(message: String)
    /// The agent answered a request with an error.
    case agentFailed(code: Int, message: String)
    /// The prompt asked for JSON and the reply wasn't JSON.
    case invalidOutput(String)
    /// No reply in time.
    case timedOut(seconds: Int)
    case cancelled
    /// The backend was shut down while the request was running.
    case shutDown
    /// This backend isn't available in this build or on this device.
    case unavailable(String)
}

extension AgentError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .binaryNotFound(lookup):
            lookup.problem ?? "The agent isn't installed."
        case let .launchFailed(path, reason):
            "LinUI couldn't start \(path): \(reason)"
        case let .agentExited(status, stderr):
            Self.exitDescription(status: status, stderr: stderr)
        case let .protocolViolation(detail):
            "The agent sent a reply LinUI doesn't understand (\(detail))."
        case let .unsupportedProtocolVersion(version):
            "The agent speaks Agent Client Protocol version \(version); LinUI speaks version "
                + "\(ACPClient.protocolVersion). Update the agent or LinUI."
        case let .authenticationRequired(message):
            "The agent needs you to sign in first. Run its login command in Terminal "
                + "(for Codex: codex login), then try again. (\(message))"
        case let .agentFailed(code, message):
            "The agent reported an error: \(message) (code \(code))."
        case let .invalidOutput(text):
            "The agent's reply wasn't the JSON LinUI asked for: \(Self.snippet(text))"
        case let .timedOut(seconds):
            "The agent didn't answer within \(seconds) seconds."
        case .cancelled:
            "The request was cancelled."
        case .shutDown:
            "The agent was stopped."
        case let .unavailable(reason):
            reason
        }
    }

    private static func exitDescription(status: Int32?, stderr: String) -> String {
        var text = "The agent stopped unexpectedly"
        if let status {
            text += " (exit status \(status))"
        }
        let output = snippet(stderr)
        return output.isEmpty ? text + "." : text + ": \(output)"
    }

    private static func snippet(_ text: String, limit: Int = 300) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else {
            return trimmed
        }
        return String(trimmed.suffix(limit))
    }
}
