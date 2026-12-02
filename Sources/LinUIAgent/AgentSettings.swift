import Foundation
import LinUICore
import Observation

/// The agent configuration of one account. Off until the user turns it on
/// and acknowledges `AgentPrivacyNote`.
public struct AgentSettings: Equatable, Sendable, Codable {
    public var backend: AgentBackendKind
    public var isEnabled: Bool
    /// The `AgentPrivacyNote.version` the user acknowledged, if any.
    public var acknowledgedPrivacyNote: Int?
    /// Binary path and extra arguments per ACP backend, keyed by raw value.
    public var commands: [String: AgentCommand]
    /// Whether saved agent session logs keep pull request diffs and code.
    /// Off: `AgentLogRedaction` takes them out before saving.
    public var keepsSessionDiffs: Bool

    public init(
        backend: AgentBackendKind = .default,
        isEnabled: Bool = false,
        acknowledgedPrivacyNote: Int? = nil,
        commands: [String: AgentCommand] = [:],
        keepsSessionDiffs: Bool = false
    ) {
        self.backend = backend
        self.isEnabled = isEnabled
        self.acknowledgedPrivacyNote = acknowledgedPrivacyNote
        self.commands = commands
        self.keepsSessionDiffs = keepsSessionDiffs
    }

    /// Changing log retention does not restart the backend.
    public var backendConfiguration: AgentSettings {
        var copy = self
        copy.keepsSessionDiffs = false
        return copy
    }

    public var hasAcknowledgedPrivacyNote: Bool {
        acknowledgedPrivacyNote == AgentPrivacyNote.version
    }

    /// Whether the agent may run: switched on, current privacy note
    /// acknowledged, and a backend this build can run.
    public var isActive: Bool {
        isEnabled && hasAcknowledgedPrivacyNote && backend.isAvailable
    }

    public func command(for backend: AgentBackendKind) -> AgentCommand {
        commands[backend.rawValue] ?? AgentCommand()
    }

    /// The selected backend's command.
    public var command: AgentCommand {
        command(for: backend)
    }

    /// Unknown backends (from a newer build) fall back to the default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawBackend = try container.decodeIfPresent(String.self, forKey: .backend)
        backend = rawBackend.flatMap(AgentBackendKind.init(rawValue:)) ?? .default
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        acknowledgedPrivacyNote = try container.decodeIfPresent(Int.self, forKey: .acknowledgedPrivacyNote)
        commands = try container.decodeIfPresent([String: AgentCommand].self, forKey: .commands) ?? [:]
        keepsSessionDiffs = try container.decodeIfPresent(Bool.self, forKey: .keepsSessionDiffs) ?? false
    }
}

/// How to launch an ACP agent binary.
public struct AgentCommand: Equatable, Sendable, Codable {
    /// A path, or empty to look for the backend's default binary.
    public var binaryPath: String
    /// Extra arguments as typed, split like a shell would (see `arguments`).
    public var extraArguments: String

    public init(binaryPath: String = "", extraArguments: String = "") {
        self.binaryPath = binaryPath
        self.extraArguments = extraArguments
    }

    /// `binaryPath`, or the backend's default command when it is empty.
    public func resolvedCommand(for backend: AgentBackendKind) -> String {
        let trimmed = binaryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? backend.defaultCommand ?? "" : trimmed
    }

    public var arguments: [String] {
        CommandLineArguments.split(extraArguments)
    }
}

/// Splits a command line into arguments the way a POSIX shell does for
/// quotes and backslashes, without expanding anything.
public enum CommandLineArguments {
    public static func split(_ line: String) -> [String] {
        var arguments: [String] = []
        var current = ""
        var inArgument = false
        var quote: Character?
        var escaped = false
        for character in line {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\", quote != "'" {
                escaped = true
                inArgument = true
                continue
            }
            if let open = quote {
                if character == open {
                    quote = nil
                } else {
                    current.append(character)
                }
                continue
            }
            if character == "'" || character == "\"" {
                quote = character
                inArgument = true
            } else if character.isWhitespace {
                if inArgument {
                    arguments.append(current)
                    current = ""
                    inArgument = false
                }
            } else {
                current.append(character)
                inArgument = true
            }
        }
        if inArgument {
            arguments.append(current)
        }
        return arguments
    }
}

/// Saves `AgentSettings` in `UserDefaults` with the Linear user they belong
/// to, like `InboxRuleStore`: the key starts with
/// `LocalAccountData.accountKeyPrefix`, so sign-out deletes it, and another
/// user starts from the defaults (agent off).
public struct AgentSettingsStore {
    public static let key = LocalAccountData.accountKeyPrefix + "agent"

    public struct Snapshot: Equatable, Sendable, Codable {
        public var version: Int
        public var userID: String?
        public var settings: AgentSettings

        public init(version: Int = 1, userID: String?, settings: AgentSettings) {
            self.version = version
            self.userID = userID
            self.settings = settings
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func removeRetiredTriageData() {
        let retiredKey = LocalAccountData.accountKeyPrefix + "triage"
        for key in defaults.dictionaryRepresentation().keys {
            if key == retiredKey || key.hasPrefix(retiredKey + ".") {
                defaults.removeObject(forKey: key)
            } else if key == Self.key || key.hasPrefix(Self.key + ".") {
                removeRetiredPreferences(forKey: key)
            }
        }
    }

    private func removeRetiredPreferences(forKey key: String) {
        guard let data = defaults.data(forKey: key),
              var snapshot = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var settings = snapshot["settings"] as? [String: Any],
              settings.removeValue(forKey: "triagePreferences") != nil
        else {
            return
        }
        snapshot["settings"] = settings
        if let updated = try? JSONSerialization.data(withJSONObject: snapshot) {
            defaults.set(updated, forKey: key)
        }
    }

    public func load() -> Snapshot? {
        guard let data = defaults.data(forKey: Self.key) else {
            return nil
        }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    public func save(_ snapshot: Snapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        defaults.set(data, forKey: Self.key)
    }

    /// Other users' settings while their workspace isn't selected.
    public var stash: AccountStash<Snapshot> {
        AccountStash(defaults: defaults, key: Self.key)
    }
}

/// The signed-in account's agent settings. Settings › Agent edits it; every
/// change is saved at once. The app calls `claim(userID:)` when the account
/// loads and `reset()` after sign-out, as with `InboxRules`.
@MainActor
@Observable
public final class AgentPreferences {
    public private(set) var settings: AgentSettings
    public private(set) var userID: String?

    @ObservationIgnored private let store: AgentSettingsStore

    public init(store: AgentSettingsStore = AgentSettingsStore()) {
        self.store = store
        store.removeRetiredTriageData()
        let saved = store.load()
        settings = saved?.settings ?? AgentSettings()
        userID = saved?.userID
    }

    /// Ties the settings to `newUserID`. Switching to another user (another
    /// workspace) stashes the current settings and brings back that user's,
    /// or the defaults with the agent off.
    public func claim(userID newUserID: String) {
        guard userID != newUserID else {
            return
        }
        if let previous = userID {
            store.stash.put(AgentSettingsStore.Snapshot(userID: previous, settings: settings), for: previous)
            settings = store.stash.take(for: newUserID)?.settings ?? AgentSettings()
        }
        userID = newUserID
        save()
    }

    /// Defaults in memory after sign-out; sign-out already deleted the saved copy.
    public func reset() {
        settings = AgentSettings()
        userID = nil
    }

    public func select(_ backend: AgentBackendKind) {
        update { $0.backend = backend }
    }

    public func setBinaryPath(_ path: String, for backend: AgentBackendKind) {
        update { settings in
            var command = settings.command(for: backend)
            command.binaryPath = path
            settings.commands[backend.rawValue] = command
        }
    }

    public func setExtraArguments(_ arguments: String, for backend: AgentBackendKind) {
        update { settings in
            var command = settings.command(for: backend)
            command.extraArguments = arguments
            settings.commands[backend.rawValue] = command
        }
    }

    /// Settings › Agent's "Keep diffs in saved agent logs".
    public func setKeepsSessionDiffs(_ keeps: Bool) {
        update { $0.keepsSessionDiffs = keeps }
    }

    /// Turns the agent on. Only the privacy note's "Turn On" button passes
    /// `true`; without the acknowledgement nothing changes.
    public func enable(acknowledgingPrivacyNote acknowledged: Bool) {
        guard acknowledged || settings.hasAcknowledgedPrivacyNote else {
            return
        }
        update { settings in
            settings.acknowledgedPrivacyNote = AgentPrivacyNote.version
            settings.isEnabled = true
        }
    }

    /// Turns the agent off. The acknowledgement stays.
    public func disable() {
        update { $0.isEnabled = false }
    }

    private func update(_ change: (inout AgentSettings) -> Void) {
        var updated = settings
        change(&updated)
        guard updated != settings else {
            return
        }
        settings = updated
        save()
    }

    private func save() {
        store.save(AgentSettingsStore.Snapshot(userID: userID, settings: settings))
    }
}
