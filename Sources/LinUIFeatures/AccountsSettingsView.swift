import AuthenticationServices
import LinearAPI
import LinUICore
import SwiftUI

/// Every signed-in Linear workspace, each with its own Sign Out, Add
/// Workspace, and the GitHub account.
struct AccountsSettingsView: View {
    let session: AuthSession
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    /// What the open confirmation signs out of.
    @State private var pendingSignOut: SignOutTarget?

    enum SignOutTarget: Equatable {
        case workspace(id: String, name: String)
        case allWorkspaces
        case sampleWorkspace
    }

    var body: some View {
        Form {
            Section {
                linearAccounts
                if let warning = session.saveWarning {
                    KeychainSaveWarningRow(text: warning) {
                        await session.retrySave()
                    }
                }
                if let notice = session.accountsNotice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                }
                actions
            } header: {
                Text("Linear")
            } footer: {
                if !session.workspaces.isEmpty {
                    Text(
                        "Each workspace is a separate sign-in. Signing out of one revokes LinUI's access to it "
                            + "at Linear and removes its saved sign-in and cached inbox from \(LinUIPlatform.deviceName); "
                            + "the others stay signed in."
                    )
                    .foregroundStyle(.secondary)
                }
            }

            GitHubAccountSection()
        }
        .formStyle(.grouped)
        .confirmationDialog(
            pendingSignOut.map { confirmationTitle($0) } ?? "",
            isPresented: Binding(
                get: { pendingSignOut != nil },
                set: {
                    if !$0 {
                        pendingSignOut = nil
                    }
                }
            ),
            presenting: pendingSignOut
        ) { target in
            Button(target == .sampleWorkspace ? "Leave" : "Sign Out", role: .destructive) {
                Task { await perform(target) }
            }
        } message: { target in
            Text(confirmationMessage(target))
        }
    }

    // MARK: - Rows

    @ViewBuilder private var linearAccounts: some View {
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
            if session.state == .sampleWorkspace {
                AccountSummary(account: .sample, isSample: true)
            }
            ForEach(session.workspaces.workspaces) { workspace in
                workspaceRows(workspace)
            }
        }
    }

    @ViewBuilder
    private func workspaceRows(_ workspace: LinearWorkspaces.Workspace) -> some View {
        let isShown = session.state == .signedIn && session.workspaces.selectedID == workspace.id
        if let account = workspace.account {
            AccountSummary(account: account)
        } else if let error = workspace.accountError {
            VStack(alignment: .leading, spacing: 8) {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Button("Try Again") {
                    Task { await session.workspaces.loadAccount(workspace.id) }
                }
                .disabled(workspace.isLoadingAccount)
            }
        } else {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading your Linear account…")
                    .foregroundStyle(.secondary)
            }
            .task { await session.workspaces.loadAccount(workspace.id) }
        }
        HStack {
            if isShown {
                Text("Shown in the window")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button("Show") {
                    session.select(workspaceID: workspace.id)
                }
            }
            Spacer()
            if session.workspaces.workspaces.count > 1 {
                Button("Sign Out…", role: .destructive) {
                    pendingSignOut = .workspace(
                        id: workspace.id,
                        name: workspace.account?.workspaceName ?? "this workspace"
                    )
                }
                .disabled(!session.canSignOut)
            }
        }
    }

    private var actions: some View {
        HStack {
            Button(addTitle) {
                let web = webAuthenticationSession
                Task {
                    await session.signIn { authorization in
                        try await web.linearCallback(for: authorization)
                    }
                }
            }
            .disabled(!session.canSignIn)
            .help("Linear's sign-in page lets you choose the workspace.")
            Spacer()
            if session.state == .sampleWorkspace {
                Button("Leave Sample Workspace…", role: .destructive) {
                    pendingSignOut = .sampleWorkspace
                }
                .disabled(!session.canSignOut)
            }
            if !session.workspaces.isEmpty {
                Button(
                    session.workspaces.workspaces.count > 1 ? "Sign Out of All…" : "Sign Out…",
                    role: .destructive
                ) {
                    pendingSignOut = .allWorkspaces
                }
                .disabled(!session.canSignOut)
            }
        }
    }

    private var addTitle: String {
        if session.isSigningIn {
            return "Waiting for Linear…"
        }
        return session.workspaces.isEmpty ? "Sign In with Linear…" : "Add Workspace…"
    }

    // MARK: - Signing out

    private func confirmationTitle(_ target: SignOutTarget) -> String {
        switch target {
        case let .workspace(_, name):
            "Sign out of \(name)?"
        case .allWorkspaces:
            session.workspaces.workspaces.count > 1 ? "Sign out of every Linear workspace?" : "Sign out of Linear?"
        case .sampleWorkspace:
            "Leave the sample workspace?"
        }
    }

    private func confirmationMessage(_ target: SignOutTarget) -> String {
        switch target {
        case .workspace:
            "LinUI revokes its access to this workspace at Linear and deletes its saved sign-in and cached "
                + "inbox. Your other workspaces stay signed in."
        case .allWorkspaces:
            "LinUI revokes its access at Linear and deletes the saved sign-ins and cached inboxes."
        case .sampleWorkspace:
            session.workspaces.isEmpty ? "" : "Your Linear workspaces stay signed in."
        }
    }

    private func perform(_ target: SignOutTarget) async {
        switch target {
        case let .workspace(id, _):
            await session.signOut(workspaceID: id)
        case .allWorkspaces:
            await session.signOut()
        case .sampleWorkspace:
            await session.leaveSampleWorkspace()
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

#Preview("Account") {
    Form {
        Section("Linear") {
            AccountSummary(account: .sample)
        }
    }
    .formStyle(.grouped)
    .frame(width: 480)
}
