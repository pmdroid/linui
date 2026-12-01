import GitHubAPI
import LinUICore
import SwiftUI

/// Shows the welcome screen or the inbox, following `AuthSession`.
public struct RootView: View {
    private let inbox: AppInbox
    /// GitHub sign-in, for the Reviews bucket. Absent in previews.
    @Environment(GitHubConnection.self) private var github: GitHubConnection?
    /// iOS has no Settings window; the sidebar's gear opens this sheet.
    @State private var showsSettings = false

    /// - Parameter inbox: owns the session, the polled inbox and its
    ///   controller. Start it at launch with `AppInbox.start()`; this view
    ///   doesn't, so closing the window leaves polling running.
    public init(inbox: AppInbox) {
        self.inbox = inbox
    }

    public var body: some View {
        Group {
            switch inbox.session.state {
            case .restoring:
                loading
            case .signedOut:
                WelcomeView(notice: inbox.session.notice) {
                    inbox.session.browseSampleWorkspace()
                }
            case .signedIn, .sampleWorkspace:
                // Nil while the offline cache is read, which is local and quick.
                if let sync = inbox.sync, let controller = inbox.controller {
                    mainWindow(sync: sync, controller: controller)
                        // A new sign-in or the sample workspace starts a fresh window state.
                        .id(ObjectIdentifier(sync))
                } else {
                    loading
                }
            }
        }
        .preferredColorScheme(.dark)
        .macWindowMinimumSize()
        // Notification and menu bar links (linui://inbox/<id>) go to the open
        // window instead of opening a second one. MainWindow selects the row.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        #if os(iOS)
            .onOpenSettings { showsSettings = true }
            .sheet(isPresented: $showsSettings) {
                SettingsView(session: inbox.session)
            }
            .onChange(of: inbox.session.state) { (_: AuthSession.State, state: AuthSession.State) in
                if state == .signedOut {
                    showsSettings = false
                }
            }
        #endif
    }

    private var loading: some View {
        ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinUITheme.window)
    }

    @ViewBuilder
    private func mainWindow(sync: InboxSync, controller: InboxController) -> some View {
        let session = inbox.session
        if session.state == .signedIn {
            MainWindow(
                sync: sync,
                controller: controller,
                replies: .linear(tokenStore: session.tokenStore),
                issues: .linear(
                    tokenStore: session.tokenStore,
                    restored: inbox.snapshot.map { Array($0.issues.values) } ?? [],
                    cache: session.cache
                ),
                reviews: github.map { ReviewQueueSync.live(
                    github: $0.tokenStore,
                    linear: session.tokenStore
                ) }
            )
        } else {
            MainWindow(sync: sync, controller: controller)
                // Pull request diffs come from SamplePullRequest, not GitHub.
                .environment(\.reviewsUseSampleData, true)
        }
    }
}

struct WelcomeView: View {
    var notice: String?
    var browseSampleWorkspace: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "tray.full")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(LinUITheme.accent)
            Text("Welcome to LinUI")
                .font(.largeTitle.weight(.semibold))
            Text("Your Linear inbox, one list per project.")
                .foregroundStyle(.secondary)
            if let notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            VStack(spacing: 10) {
                // Sign-in with Linear (OAuth + PKCE) is wired in a later change.
                Button("Sign in with Linear") {}
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(true)
                Button("Browse the sample workspace") {
                    browseSampleWorkspace()
                }
                .buttonStyle(.borderless)
            }
            .padding(.top, 8)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinUITheme.window)
    }
}

#Preview("Welcome") {
    WelcomeView(notice: "Your Linear session ended. Sign in again.") {}
}
