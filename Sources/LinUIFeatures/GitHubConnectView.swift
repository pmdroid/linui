import GitHubAPI
import SwiftUI

/// The connect prompt and device-code step, shared by the review pane and
/// Settings. Renders nothing once GitHub is connected.
struct GitHubConnectView: View {
    let connection: GitHubConnection
    /// The review pane explains why GitHub is needed; Settings doesn't.
    var showsIntro = true

    var body: some View {
        switch connection.state {
        case .restoring:
            ProgressView()
        case .disconnected:
            prompt
        case .requestingCode, .finishing:
            VStack(spacing: 12) {
                ProgressView()
                Text(connection
                    .state == .finishing ? "Loading your GitHub account…" : "Asking GitHub for a code…")
                    .foregroundStyle(.secondary)
                Button("Cancel") { connection.cancelConnect() }
            }
        case let .awaitingUser(authorization):
            DeviceCodeView(authorization: authorization) {
                connection.cancelConnect()
            }
        case .connected:
            EmptyView()
        }
    }

    private var prompt: some View {
        VStack(spacing: 14) {
            if showsIntro {
                Image(systemName: "arrow.triangle.pull")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(LinUITheme.accent)
                Text("Connect GitHub to review pull requests")
                    .font(.title3.weight(.semibold))
                Text("""
                LinUI reads pull requests, changed files and review comments through GitHub. \
                Your inbox and issues work without it.
                """)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)
            }
            if let notice = connection.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            Button("Connect GitHub") { connection.connect() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!connection.isConfigured)
            if !connection.isConfigured {
                Text(GitHubConnection.notConfiguredNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
        }
    }
}

/// Shows the one-time code to enter on github.com/login/device. GitHub's
/// device flow has no link that pre-fills the code, so the code is large and
/// selectable.
private struct DeviceCodeView: View {
    let authorization: GitHubDeviceAuthorization
    let cancel: @MainActor () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 14) {
            Text("Enter this code on GitHub")
                .font(.headline)
            Text(authorization.userCode)
                .font(.system(size: 30, weight: .semibold, design: .monospaced))
                .textSelection(.enabled)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
            Button("Open GitHub") {
                openURL(authorization.verificationURI)
            }
            .buttonStyle(.borderedProminent)
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("Waiting for GitHub. The code expires in")
                Text(authorization.expiresAt, style: .relative)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Button("Cancel", action: cancel)
                .buttonStyle(.borderless)
        }
    }
}
