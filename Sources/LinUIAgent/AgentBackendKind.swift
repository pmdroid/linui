import Foundation

/// The agent backends Settings › Agent offers. Only Codex over ACP is built;
/// the others are listed so the choice, the settings format and the
/// `AgentBackend` protocol already have room for them.
public enum AgentBackendKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case codexACP = "codex-acp"
    case claudeCodeACP = "claude-code-acp"
    case openAICompatible = "openai-compatible"
    case onDevice = "on-device"

    public static let `default` = AgentBackendKind.codexACP

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .codexACP: "Codex via ACP"
        case .claudeCodeACP: "Claude Code via ACP"
        case .openAICompatible: "OpenAI-compatible API"
        case .onDevice: "On-device"
        }
    }

    /// The agent's short name for triage labels, such as "Codex · 4 suggestions".
    public var agentName: String {
        switch self {
        case .codexACP: "Codex"
        case .claudeCodeACP: "Claude Code"
        case .openAICompatible: "Agent"
        case .onDevice: "On-device model"
        }
    }

    public var summary: String {
        switch self {
        case .codexACP:
            "Uses the Codex CLI over the Agent Client Protocol. Runs on this Mac."
        case .claudeCodeACP:
            "Same ACP client, pointed at the Claude Code CLI."
        case .openAICompatible:
            "Sends prompts to an OpenAI-compatible API with an API key from your Keychain."
        case .onDevice:
            "Runs Apple's on-device model. Nothing leaves this Mac."
        }
    }

    /// Whether this build can run the backend.
    public var isAvailable: Bool {
        self == .codexACP
    }

    /// Whether the backend is a local binary spoken to over ACP, with a
    /// binary path and extra arguments.
    public var usesACPBinary: Bool {
        self == .codexACP || self == .claudeCodeACP
    }

    /// The binary looked for when no path is set.
    public var defaultCommand: String? {
        switch self {
        case .codexACP: "codex-acp"
        case .claudeCodeACP: "claude-code-acp"
        case .openAICompatible, .onDevice: nil
        }
    }

    /// How to install `defaultCommand`.
    public var installHint: String? {
        switch self {
        case .codexACP:
            "Install it with `npm install -g @agentclientprotocol/codex-acp`, then sign in once with "
                + "`codex login` (or set its full path below)."
        case .claudeCodeACP, .openAICompatible, .onDevice:
            nil
        }
    }

    /// Variables added to the agent's environment unless already set.
    /// Codex starts in read-only mode: triage only reads.
    public var processEnvironment: [String: String] {
        switch self {
        case .codexACP: ["INITIAL_AGENT_MODE": "read-only"]
        case .claudeCodeACP, .openAICompatible, .onDevice: [:]
        }
    }
}

/// What Settings › Agent shows before the agent can be turned on, and what
/// the user acknowledges.
public enum AgentPrivacyNote {
    /// Bump when the note changes in a way users must read again; an older
    /// acknowledgement then no longer enables the agent.
    /// Version 2 (guided review): pull request diffs and commit messages are sent too.
    /// Version 3 (review suggestions): existing reviews, review comments and CI check results too.
    public static let version = 3

    public static let text = """
    When the agent is on, triage sends notification text, issue titles, descriptions and comments, \
    and linked pull request metadata to the selected agent. Guided review sends the pull request's \
    title, description, commit messages and diff (the changed code), and the linked issue's title and \
    description. Review suggestions send the same, plus the pull request's existing reviews and \
    review comments and its CI check results. The agent never gets your Linear or GitHub tokens, and \
    it can't change anything in Linear or GitHub: you apply or dismiss each suggestion yourself, and \
    only your own button press submits a review. Codex via ACP runs on this Mac, but Codex usually \
    sends that text on to OpenAI through your existing Codex, ChatGPT or API login.
    """

    /// The short form Settings › Agent shows above the full `text`. It
    /// isn't what users acknowledge, so changing it doesn't bump `version`.
    public static let summary = """
    The selected agent gets notification and issue text and, for guided review and review suggestions, \
    pull request diffs, reviews and CI results. It never gets your tokens and can't change anything. \
    Codex usually sends that text on to OpenAI.
    """
}
