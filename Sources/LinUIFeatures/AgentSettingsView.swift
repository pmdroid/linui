#if os(macOS)
    import LinUIAgent
    import LinUICore
    import SwiftUI

    /// Settings › Agent. The app puts its `AppInbox` in the environment; it
    /// owns the signed-in account's `AgentPreferences`.
    struct AgentSettingsTab: View {
        @Environment(AppInbox.self) private var inbox: AppInbox?

        var body: some View {
            if let inbox {
                AgentSettingsView(preferences: inbox.agent)
            } else {
                Text("The agent is not set up in this window.")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    struct AgentSettingsView: View {
        let preferences: AgentPreferences
        @AppStorage("agent.autoAskCodex") private var autoAskCodex = false
        @State private var confirmsEnable = false
        @State private var lookup: BinaryLookup?
        @State private var showsCommand = false
        @State private var showsPrivacyNote = false

        private var settings: AgentSettings {
            preferences.settings
        }

        var body: some View {
            Form {
                enableSection
                backendSection
                if settings.backend.usesACPBinary {
                    binarySection
                }
                privacySection
                Section("PR review") {
                    Toggle("Ask Codex automatically for review requests", isOn: $autoAskCodex)
                        .help("Applies to reviews you navigate to. Notifications require an Ask Codex click.")
                }
            }
            .formStyle(.grouped)
            .alert("Turn on the agent?", isPresented: $confirmsEnable) {
                Button("Turn On") {
                    preferences.enable(acknowledgingPrivacyNote: true)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AgentPrivacyNote.text)
            }
            .task(id: [settings.backend.rawValue, settings.command.binaryPath]) {
                refreshLookup()
            }
        }

        private var enableSection: some View {
            Section {
                Toggle("Enable review suggestions", isOn: Binding(
                    get: { settings.isEnabled },
                    set: { (isOn: Bool) in
                        if !isOn {
                            preferences.disable()
                        } else if settings.hasAcknowledgedPrivacyNote {
                            preferences.enable(acknowledgingPrivacyNote: false)
                        } else {
                            confirmsEnable = true
                        }
                    }
                ))
                if settings.isEnabled, !settings.hasAcknowledgedPrivacyNote {
                    // An older note was acknowledged: the agent stays off until this one is.
                    Label(
                        "The privacy note changed. The agent is off until you read and accept it.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.orange)
                    Button("Review Privacy Note…") {
                        confirmsEnable = true
                    }
                }
                if settings.isEnabled, !settings.backend.isAvailable {
                    Label(
                        "\(settings.backend.title) isn't available yet. Choose Codex via ACP to use the agent.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.orange)
                }
            } header: {
                Text("Agent features")
            } footer: {
                Text("You can apply or dismiss suggested reviews.")
                    .foregroundStyle(.secondary)
            }
        }

        private var backendSection: some View {
            Section {
                ForEach(AgentBackendKind.allCases) { (kind: AgentBackendKind) in
                    AgentBackendRow(kind: kind, isSelected: settings.backend == kind) {
                        preferences.select(kind)
                    }
                }
            } header: {
                Text("Backend")
            }
        }

        private var binarySection: some View {
            Section {
                binaryStatus
                DisclosureGroup(isExpanded: $showsCommand) {
                    TextField("Binary path", text: Binding(
                        get: { settings.command.binaryPath },
                        set: { preferences.setBinaryPath($0, for: settings.backend) }
                    ), prompt: Text(settings.backend.defaultCommand ?? ""))
                        .font(.body.monospaced())
                    TextField("Extra arguments", text: Binding(
                        get: { settings.command.extraArguments },
                        set: { preferences.setExtraArguments($0, for: settings.backend) }
                    ), prompt: Text("None"))
                        .font(.body.monospaced())
                    Text(binaryFooter)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } label: {
                    HStack {
                        Text("Binary path and arguments")
                        Spacer()
                        if !commandSummary.isEmpty {
                            Text(commandSummary)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(settings.backend.title)
            }
        }

        /// Shown beside the collapsed path and arguments, so a custom
        /// command isn't hidden.
        private var commandSummary: String {
            let command = settings.command
            let isCustomPath = !command.binaryPath.trimmingCharacters(in: .whitespaces).isEmpty
            let hasArguments = !command.extraArguments.trimmingCharacters(in: .whitespaces).isEmpty
            switch (isCustomPath, hasArguments) {
            case (true, true): return "Custom path, arguments"
            case (true, false): return "Custom path"
            case (false, true): return "Arguments"
            case (false, false): return ""
            }
        }

        private var binaryFooter: String {
            let command = settings.backend.defaultCommand ?? "the agent"
            return "Leave the path empty to look for \(command) in PATH and the Homebrew, npm, Bun, "
                + "Volta, mise and nvm folders. LinUI starts it when you ask for a review."
        }

        private var binaryStatus: some View {
            HStack(alignment: .firstTextBaseline) {
                if let lookup, let path = lookup.path {
                    Label("Found at \(path)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .textSelection(.enabled)
                } else if let problem = lookup?.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Check Again") {
                    refreshLookup()
                }
            }
        }

        private var privacySection: some View {
            Section {
                Label {
                    Text(AgentPrivacyNote.summary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock")
                        .foregroundStyle(LinUITheme.accent)
                }
                DisclosureGroup("Full privacy note", isExpanded: $showsPrivacyNote) {
                    Text(AgentPrivacyNote.text)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Toggle(isOn: Binding(
                    get: { settings.keepsSessionDiffs },
                    set: { (keeps: Bool) in preferences.setKeepsSessionDiffs(keeps) }
                )) {
                    Text("Keep diffs in saved agent session logs")
                    Text("The Agent sessions panel saves your last \(AgentRunLog.savedLimit) runs. "
                        + "Without this, diffs and code are taken out before they are saved.")
                }
            } header: {
                Text("Privacy")
            } footer: {
                if settings.hasAcknowledgedPrivacyNote {
                    Text("You acknowledged this note when you turned the agent on.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("The agent stays off until you turn it on and acknowledge this note.")
                        .foregroundStyle(.secondary)
                }
            }
        }

        private func refreshLookup() {
            lookup = AgentBackends.lookup(for: settings)
        }
    }

    /// One backend choice: a radio button, its name and what it does.
    /// Backends this build can't run yet are listed, marked Later.
    struct AgentBackendRow: View {
        let kind: AgentBackendKind
        let isSelected: Bool
        let select: () -> Void

        var body: some View {
            Button(action: select) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(isSelected ? LinUITheme.accent : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(kind.title)
                            if kind == .default {
                                badge("Default")
                            } else if !kind.isAvailable {
                                badge("Later")
                            }
                        }
                        Text(kind.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!kind.isAvailable && !isSelected)
            .opacity(kind.isAvailable || isSelected ? 1 : 0.6)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }

        private func badge(_ title: String) -> some View {
            Text(title)
                .font(.caption2)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(LinUITheme.card, in: Capsule())
        }
    }

    #Preview("Agent") {
        AgentSettingsView(preferences: AgentPreferences())
            .frame(width: 480, height: 560)
    }
#endif
