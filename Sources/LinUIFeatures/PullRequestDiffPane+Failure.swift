import GitHubAPI
import SwiftUI

/// What the review pane shows when the pull request didn't load: the
/// GitHub connect prompt without an account, the error with Try Again
/// otherwise. Both keep the links to the pull request in Linear.
extension PullRequestDiffPane {
    @ViewBuilder
    func failure(_ error: PullRequestLoadError) -> some View {
        if error.needsGitHubConnection, let github, github.account == nil {
            // The prompt explains why GitHub is needed and runs the device flow.
            ScrollView {
                VStack(spacing: 16) {
                    GitHubConnectView(connection: github)
                    linearLinks
                }
                .frame(maxWidth: 520)
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
                .padding(32)
                .frame(maxWidth: .infinity)
            }
        } else {
            failureMessage(error)
        }
    }

    /// Where the pull request can be read without GitHub: Linear's guided
    /// review and the linked issue.
    @ViewBuilder
    private var linearLinks: some View {
        if guidedReviewURL != nil || issueURL != nil {
            HStack(spacing: 12) {
                if let guidedReviewURL {
                    Button {
                        openURL(guidedReviewURL)
                    } label: {
                        Label("Open guided review in Linear", systemImage: "signpost.right")
                    }
                }
                if let issueURL {
                    Button("Open \(issueIdentifier ?? "issue") in Linear") {
                        openURL(issueURL)
                    }
                }
            }
            .controlSize(.small)
        }
    }

    private func failureMessage(_ error: PullRequestLoadError) -> some View {
        ContentUnavailableView {
            Label(error.title, systemImage: error.isAccessProblem ? "lock" : "exclamationmark.triangle")
        } description: {
            Text(error.message)
        } actions: {
            Button("Try Again") {
                Task { await model.load() }
            }
            if case let .ssoRequired(url) = error, let url {
                Button("Authorize on GitHub") {
                    openURL(url)
                }
            }
            Button("Open on GitHub") {
                openURL(model.ref.url)
            }
            if let guidedReviewURL {
                Button("Open guided review in Linear") {
                    openURL(guidedReviewURL)
                }
            }
            if let issueURL {
                Button("Open in Linear") {
                    openURL(issueURL)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
