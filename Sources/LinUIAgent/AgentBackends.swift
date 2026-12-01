import Foundation

/// Builds the backend the settings select. New backends (Claude Code over
/// ACP, an OpenAI-compatible API, Foundation Models) get a case here and an
/// `AgentBackend` of their own; nothing else needs to change.
public enum AgentBackends {
    /// The configured backend, or nil while the agent is off. A backend this
    /// build can't run fails `startSession` with `AgentError.unavailable`.
    public static func make(
        for settings: AgentSettings,
        locator: AgentBinaryLocator = AgentBinaryLocator()
    ) -> (any AgentBackend)? {
        guard settings.isActive else {
            return nil
        }
        switch settings.backend {
        case .codexACP:
            #if os(macOS) || os(Linux)
                return ACPBackend.localProcess(
                    kind: settings.backend,
                    command: settings.command.resolvedCommand(for: settings.backend),
                    arguments: settings.command.arguments,
                    locator: locator
                )
            #else
                return UnavailableBackend(
                    kind: settings.backend,
                    reason: "\(settings.backend.title) runs only in LinUI for Mac."
                )
            #endif
        case .claudeCodeACP, .openAICompatible, .onDevice:
            return UnavailableBackend(
                kind: settings.backend,
                reason: "\(settings.backend.title) isn't available in this version of LinUI yet."
            )
        }
    }

    /// Whether the selected backend's binary is installed, for Settings.
    /// Nil for backends without a binary.
    public static func lookup(
        for settings: AgentSettings,
        backend: AgentBackendKind? = nil,
        locator: AgentBinaryLocator = AgentBinaryLocator()
    ) -> BinaryLookup? {
        let backend = backend ?? settings.backend
        guard backend.usesACPBinary else {
            return nil
        }
        return locator.locate(
            settings.command(for: backend).resolvedCommand(for: backend),
            installHint: backend.installHint
        )
    }
}

/// Stands in for a backend this build or device can't run.
public struct UnavailableBackend: AgentBackend {
    public let kind: AgentBackendKind
    public let reason: String

    public init(kind: AgentBackendKind, reason: String) {
        self.kind = kind
        self.reason = reason
    }

    public func startSession() async throws -> any AgentSession {
        throw AgentError.unavailable(reason)
    }

    public func shutdown() async {}
}
