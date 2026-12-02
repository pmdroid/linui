public enum AgentOffReason: Equatable, Sendable {
    /// Settings › Agent is off.
    case disabled
    /// The agent is on, but the current `AgentPrivacyNote` wasn't acknowledged.
    case privacyNoteNotAcknowledged
    /// The selected backend can't run in this build.
    case backendUnavailable(AgentBackendKind)
    /// The settings allow the agent, but the app has no backend running.
    case noBackend

    public var message: String {
        switch self {
        case .disabled:
            "The agent is off. Turn it on in Settings › Agent to ask Codex for a review."
        case .privacyNoteNotAcknowledged:
            "The agent is off until you read and accept the privacy note in Settings › Agent."
        case let .backendUnavailable(kind):
            "The agent is off: \(kind.title) isn't available in this version of LinUI."
        case .noBackend:
            "The agent is off. It hasn't started yet."
        }
    }

    public static func resolve(for settings: AgentSettings) -> AgentOffReason? {
        if !settings.isEnabled {
            return .disabled
        }
        if !settings.hasAcknowledgedPrivacyNote {
            return .privacyNoteNotAcknowledged
        }
        if !settings.backend.isAvailable {
            return .backendUnavailable(settings.backend)
        }
        return settings.isActive ? nil : .disabled
    }
}
