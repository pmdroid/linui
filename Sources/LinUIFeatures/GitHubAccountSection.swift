import GitHubAPI
import LinUICore
import SwiftUI

/// Settings › Accounts › GitHub: the connected account and Sign Out, or the
/// connect flow when GitHub isn't connected. GitHub sign-out is separate from
/// Linear's and leaves the Linear sign-in alone.
struct GitHubAccountSection: View {
    @Environment(GitHubConnection.self) private var connection: GitHubConnection?
    @State private var confirmsSignOut = false

    var body: some View {
        Section {
            if let connection {
                if let account = connection.account {
                    connectedRow(account)
                    if let warning = connection.saveWarning {
                        KeychainSaveWarningRow(text: warning) {
                            await connection.retrySave()
                        }
                    }
                } else {
                    GitHubConnectView(connection: connection, showsIntro: false)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            } else {
                LabeledContent("Account") {
                    Text("Not connected")
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("GitHub")
        } footer: {
            Text(footer)
                .foregroundStyle(.secondary)
        }
        .confirmationDialog("Sign out of GitHub?", isPresented: $confirmsSignOut) {
            Button("Sign Out", role: .destructive) {
                Task { await connection?.signOut() }
            }
        } message: {
            Text("LinUI deletes the saved GitHub token from this Mac. Your Linear sign-in stays.")
        }
    }

    private func connectedRow(_ account: GitHubAccount) -> some View {
        HStack(spacing: 12) {
            AvatarView(
                person: Person(
                    id: String(account.id),
                    displayName: account.displayName,
                    avatarURL: account.avatarURL
                ),
                size: 36
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName)
                    .font(.headline)
                Text("@\(account.login)")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            Button("Sign Out…", role: .destructive) {
                confirmsSignOut = true
            }
        }
    }

    private var footer: AttributedString {
        let text = connection?.account == nil
            ? "Used for the pull request review pane. Your Linear sign-in is separate."
            : """
            Sign Out removes the GitHub token from this Mac. To revoke LinUI's access, \
            open [Authorized GitHub Apps](\(GitHubAuthEndpoint.authorizedApps.absoluteString)).
            """
        return (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}
