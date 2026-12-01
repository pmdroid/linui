import GitHubAPI
import SwiftUI

/// The GitHub part of the Review tab and the review pane, under the
/// Review changes buttons.
///
/// Without a GitHub connection it shows the connect prompt; the rest of the
/// app keeps working. The `GitHubConnection` comes from the environment and
/// is missing only in previews.
struct GitHubReviewStatus: View {
    @Environment(GitHubConnection.self) private var github: GitHubConnection?

    var body: some View {
        if let github {
            if let account = github.account {
                Label(
                    "Reading pull requests as @\(account.login) on GitHub.",
                    systemImage: "checkmark.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                GitHubConnectView(connection: github)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
            }
        } else {
            Label("Diffs and review comments load after GitHub sign-in.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
