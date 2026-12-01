import LinUICore
import SwiftUI

/// The Settings window (⌘,). Choices are stored in UserDefaults, so they
/// persist across launches; `MainWindow` applies poll changes to the running
/// scheduler.
public struct SettingsView: View {
    enum Tab: String {
        case general
        case notifications
        case filters
        case agent
        case accounts

        /// Where the selected tab is stored. Setting it before opening
        /// Settings opens that tab (the Muted bucket's Edit Rules…).
        static let storageKey = "settings.selectedTab"
    }

    private let session: AuthSession
    @AppStorage(Tab.storageKey) private var tab = Tab.general

    public init(session: AuthSession) {
        self.session = session
    }

    public var body: some View {
        #if os(macOS)
            TabView(selection: $tab) {
                GeneralSettingsView()
                    .tabItem { Label("General", systemImage: "gearshape") }
                    .tag(Tab.general)
                NotificationsSettingsTab()
                    .tabItem { Label("Notifications", systemImage: "bell.badge") }
                    .tag(Tab.notifications)
                FiltersSettingsTab()
                    .tabItem { Label("Filters", systemImage: "line.3.horizontal.decrease.circle") }
                    .tag(Tab.filters)
                AgentSettingsTab()
                    .tabItem { Label("Agent", systemImage: "sparkles") }
                    .tag(Tab.agent)
                AccountsSettingsView(session: session)
                    .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
                    .tag(Tab.accounts)
            }
            .frame(width: 480)
            .fixedSize(horizontal: false, vertical: true)
        #else
            SettingsSheet(session: session)
        #endif
    }
}

#if os(iOS)
    /// Settings on iPhone and iPad: a sheet with the same pages as the Mac
    /// window's tabs.
    struct SettingsSheet: View {
        let session: AuthSession
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                List {
                    NavigationLink {
                        GeneralSettingsView()
                            .navigationTitle("General")
                    } label: {
                        Label("General", systemImage: "gearshape")
                    }
                    NavigationLink {
                        NotificationsSettingsTab()
                            .navigationTitle("Notifications")
                    } label: {
                        Label("Notifications", systemImage: "bell.badge")
                    }
                    NavigationLink {
                        FiltersSettingsTab()
                            .navigationTitle("Filters")
                    } label: {
                        Label("Filters", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    NavigationLink {
                        AccountsSettingsView(session: session)
                            .navigationTitle("Accounts")
                    } label: {
                        Label("Accounts", systemImage: "person.crop.circle")
                    }
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            dismiss()
                        }
                    }
                }
            }
        }
    }
#endif

/// Appearance, poll intervals, inbox behaviour and, on macOS, Open at Login.
struct GeneralSettingsView: View {
    @AppStorage(AppearancePreference.storageKey)
    private var appearance = AppearancePreference.defaultValue
    @AppStorage(PollSettings.activeIntervalKey)
    private var activeSeconds = PollConfiguration.default.activeInterval
    @AppStorage(PollSettings.inactiveIntervalKey)
    private var inactiveSeconds = PollConfiguration.default.inactiveInterval
    @AppStorage(InboxPreferences.autoMarkReadKey)
    private var autoMarkRead = InboxPreferences.autoMarkReadDefault
    #if os(macOS)
        @State private var launchAtLogin = LaunchAtLogin()
    #endif

    var body: some View {
        Form {
            #if os(macOS)
                startupSection
            #endif
            appearanceSection
            Section {
                Picker("While LinUI is active", selection: $activeSeconds) {
                    ForEach(PollConfiguration.activeIntervalChoices, id: \.self) { seconds in
                        Text(PollSettings.label(for: seconds)).tag(seconds)
                    }
                }
                Picker("In the background", selection: $inactiveSeconds) {
                    ForEach(PollConfiguration.inactiveIntervalChoices, id: \.self) { seconds in
                        Text(PollSettings.label(for: seconds)).tag(seconds)
                    }
                }
            } header: {
                Text("Check the inbox every")
            } footer: {
                Text(PollSettings.budgetNote(activeSeconds: activeSeconds))
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Mark notifications as read when opened", isOn: $autoMarkRead)
            } header: {
                Text("Inbox")
            }
        }
        .formStyle(.grouped)
    }

    private var appearanceSection: some View {
        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppearancePreference.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
        } footer: {
            Text(appearanceFooter)
                .foregroundStyle(.secondary)
        }
    }

    private var appearanceFooter: String {
        #if os(macOS)
            "System follows Light or Dark in System Settings › Appearance, also while LinUI is open."
        #else
            "System follows Light or Dark in Settings › Display & Brightness."
        #endif
    }

    #if os(macOS)
        private var startupSection: some View {
            Section {
                Toggle("Open LinUI at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))
                if launchAtLogin.status == .requiresApproval {
                    HStack {
                        Text("Allow LinUI in Login Items to finish turning this on.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items…") {
                            launchAtLogin.openLoginItemsSettings()
                        }
                    }
                }
                if let error = launchAtLogin.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Startup")
            } footer: {
                Text("Closing the window keeps LinUI checking your inbox from the menu bar. "
                    + "Quit it from the menu bar icon.")
                    .foregroundStyle(.secondary)
            }
            .onAppear {
                launchAtLogin.refresh()
            }
        }
    #endif
}

/// Local notification settings. The app puts its `InboxNotifier` in the
/// environment; previews without one show a placeholder.
struct NotificationsSettingsTab: View {
    @Environment(InboxNotifier.self) private var notifier: InboxNotifier?

    var body: some View {
        if let notifier {
            NotificationSettingsView(notifier: notifier)
        } else {
            Text("Notifications are not set up in this window.")
                .foregroundStyle(.secondary)
                .padding()
        }
    }
}

/// The Linear and GitHub accounts, each with its own Sign Out.
struct AccountsSettingsView: View {
    let session: AuthSession
    @State private var confirmsSignOut = false

    var body: some View {
        Form {
            Section {
                linearAccount
                if let warning = session.saveWarning {
                    KeychainSaveWarningRow(text: warning) {
                        await session.retrySave()
                    }
                }
                if session.state == .signedIn || session.state == .sampleWorkspace {
                    HStack {
                        Spacer()
                        Button(signOutTitle, role: .destructive) {
                            confirmsSignOut = true
                        }
                        .disabled(!session.canSignOut)
                    }
                }
            } header: {
                Text("Linear")
            } footer: {
                if session.state == .signedIn {
                    Text("Signing out revokes LinUI's access at Linear and removes the saved sign-in "
                        +
                        "and cached inbox data from \(LinUIPlatform.deviceName). Settings on this page stay.")
                        .foregroundStyle(.secondary)
                }
            }

            GitHubAccountSection()
        }
        .formStyle(.grouped)
        .confirmationDialog(
            session.state == .sampleWorkspace ? "Leave the sample workspace?" : "Sign out of Linear?",
            isPresented: $confirmsSignOut
        ) {
            Button(session.state == .sampleWorkspace ? "Leave" : "Sign Out", role: .destructive) {
                Task { await session.signOut() }
            }
        } message: {
            if session.state == .signedIn {
                Text("LinUI revokes its access at Linear and deletes the saved sign-in and cached inbox.")
            }
        }
    }

    private var signOutTitle: String {
        session.state == .sampleWorkspace ? "Leave Sample Workspace…" : "Sign Out…"
    }

    @ViewBuilder private var linearAccount: some View {
        switch session.state {
        case .restoring:
            ProgressView()
                .controlSize(.small)
        case .signedOut:
            LabeledContent("Account") {
                Text("Not signed in")
                    .foregroundStyle(.secondary)
            }
        case .signedIn, .sampleWorkspace:
            if let account = session.account {
                AccountSummary(account: account, isSample: session.state == .sampleWorkspace)
            } else if let error = session.accountError {
                VStack(alignment: .leading, spacing: 8) {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Button("Try Again") {
                        Task { await session.loadAccount() }
                    }
                    .disabled(session.isLoadingAccount)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading your Linear account…")
                        .foregroundStyle(.secondary)
                }
                .task { await session.loadAccount() }
            }
        }
    }
}

struct AccountSummary: View {
    var account: LinearAccount
    var isSample = false

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(person: account.person, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.person.displayName)
                    .font(.headline)
                Text(isSample ? "Sample data, not a Linear account" : account.email)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        LabeledContent("Workspace") {
            if let url = account.workspaceURL, !isSample {
                Link(account.workspaceName, destination: url)
            } else {
                Text(account.workspaceName)
            }
        }
    }
}

#Preview("General") {
    GeneralSettingsView()
        .frame(width: 480)
}

#Preview("Account") {
    Form {
        Section("Linear") {
            AccountSummary(account: .sample)
        }
    }
    .formStyle(.grouped)
    .frame(width: 480)
}
