import GitHubAPI
import SwiftUI

/// A strip above the main window while a refreshed Linear or GitHub token is
/// only in memory because the Keychain write failed. Try Again writes it
/// again; the stores also retry on their own.
struct KeychainSaveBanner: View {
    let session: AuthSession
    let github: GitHubConnection?

    var body: some View {
        VStack(spacing: 0) {
            if let warning = session.saveWarning {
                row(warning) {
                    await session.retrySave()
                }
            }
            if let github, let warning = github.saveWarning {
                row(warning) {
                    await github.retrySave()
                }
            }
        }
    }

    private func row(_ text: String, retry: @escaping @MainActor @Sendable () async -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Try Again") {
                Task { await retry() }
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }
}

extension View {
    /// Shows `KeychainSaveBanner` above the content while a save failed.
    func keychainSaveBanner(session: AuthSession, github: GitHubConnection?) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            KeychainSaveBanner(session: session, github: github)
        }
    }
}

/// The same warning inside a Settings section.
struct KeychainSaveWarningRow: View {
    let text: String
    let retry: @MainActor @Sendable () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .textSelection(.enabled)
            Button("Try Again") {
                Task { await retry() }
            }
        }
    }
}
