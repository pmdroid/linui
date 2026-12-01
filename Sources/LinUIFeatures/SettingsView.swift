import LinUICore
import SwiftUI

/// The Settings window (⌘,). Choices are stored in UserDefaults, so they
/// persist across launches; `MainWindow` applies poll changes to the running
/// scheduler.
public struct SettingsView: View {
    enum Tab: String {
        case general
        case accounts
    }

    private let session: AuthSession
    @AppStorage("settings.selectedTab") private var tab = Tab.general

    public init(session: AuthSession) {
        self.session = session
    }

    public var body: some View {
        TabView(selection: $tab) {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(Tab.general)
            AccountsSettingsView(session: session)
                .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
                .tag(Tab.accounts)
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Poll intervals and inbox behaviour.
struct GeneralSettingsView: View {
    @AppStorage(PollSettings.activeIntervalKey)
    private var activeSeconds = PollConfiguration.default.activeInterval
    @AppStorage(PollSettings.inactiveIntervalKey)
    private var inactiveSeconds = PollConfiguration.default.inactiveInterval
    @AppStorage(InboxPreferences.autoMarkReadKey)
    private var autoMarkRead = InboxPreferences.autoMarkReadDefault

    var body: some View {
        Form {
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
}

/// The Linear account with Sign Out, and a placeholder for GitHub.
struct AccountsSettingsView: View {
    let session: AuthSession
    @State private var confirmsSignOut = false

    var body: some View {
        Form {
            Section {
                linearAccount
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
                        + "and cached inbox data from this Mac. Settings on this page stay.")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Account") {
                    Text("Not connected")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Connect GitHub…") {}
                        .disabled(true)
                }
            } header: {
                Text("GitHub")
            } footer: {
                Text("Connecting GitHub for the pull request review pane comes in a later version.")
                    .foregroundStyle(.secondary)
            }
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
