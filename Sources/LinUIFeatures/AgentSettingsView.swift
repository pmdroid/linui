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

    /// The inbox triage agent: on/off, which backend, where its binary is,
    /// and what it gets to see. Turning it on shows the privacy note first.
    struct AgentSettingsView: View {
        let preferences: AgentPreferences
        @State private var confirmsEnable = false
        @State private var lookup: BinaryLookup?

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
                sentFieldsSection
            }
            .formStyle(.grouped)
            .alert("Turn on the triage agent?", isPresented: $confirmsEnable) {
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
                Toggle("Suggest triage for new notifications", isOn: Binding(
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
                if settings.isEnabled, !settings.backend.isAvailable {
                    Label(
                        "\(settings.backend.title) isn't available yet. Choose Codex via ACP to use the agent.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.orange)
                }
            } header: {
                Text("Inbox triage agent")
            } footer: {
                Text("Suggestions appear on inbox rows. The agent never changes anything in Linear or "
                    + "GitHub on its own: you apply or dismiss each suggestion.")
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
                binaryStatus
            } header: {
                Text(settings.backend.title)
            } footer: {
                Text(binaryFooter)
                    .foregroundStyle(.secondary)
            }
        }

        private var binaryFooter: String {
            let command = settings.backend.defaultCommand ?? "the agent"
            return "Leave the path empty to look for \(command) in PATH and the Homebrew, npm, Bun, "
                + "Volta, mise and nvm folders. LinUI starts it only when triage runs."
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
                    Text(AgentPrivacyNote.text)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock")
                        .foregroundStyle(LinUITheme.accent)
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

        /// Exactly what one notification's triage context holds: the keys
        /// `TriagePrompt` builds, so this list can't drift from the code.
        private var sentFieldsSection: some View {
            Section {
                ForEach(TriagePrompt.sentFields) { (field: TriageSentField) in
                    LabeledContent {
                        Text(field.description)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } label: {
                        Text(field.name)
                            .font(.body.monospaced())
                    }
                }
                Text(TriagePrompt.notSent)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("What triage sends")
            } footer: {
                Text(sentFieldsFooter)
                    .foregroundStyle(.secondary)
            }
        }

        private var sentFieldsFooter: String {
            "For each new unread notification that no mute rule hides, LinUI sends these fields, with "
                + "LinUI's triage instructions and reply format, to \(settings.backend.title), the backend "
                + "selected above, in batches of up to \(TriagePlanner().batchSize). The sample workspace "
                + "uses a built-in sample agent instead, and nothing leaves this Mac."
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
            .frame(width: 480, height: 640)
    }
#endif
