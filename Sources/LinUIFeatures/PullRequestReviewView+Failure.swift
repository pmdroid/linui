import GitHubAPI
import SwiftUI

/// What the review pane shows when the pull request didn't load: the
/// GitHub connect prompt without an account, the error with Try Again
/// otherwise. Both keep the links to the pull request in Linear.
extension PullRequestReviewView {
    @ViewBuilder
    func failure(_ error: PullRequestLoadError) -> some View {
        if error.needsGitHubConnection, let github, github.account == nil {
            // The prompt explains why GitHub is needed and runs the device flow.
            ScrollView {
                VStack(spacing: 16) {
                    GitHubConnectView(connection: github)
                    if let issueURL {
                        Link("Open in Linear", destination: issueURL)
                    }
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
            if let issueURL {
                Button("Open in Linear") {
                    openURL(issueURL)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
