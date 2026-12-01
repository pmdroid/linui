import AuthenticationServices
import GitHubAPI
import LinearAPI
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
                welcome
            case .signedIn, .sampleWorkspace:
                // Nil while the offline cache is read, which is local and quick.
                if let sync = inbox.sync, let controller = inbox.controller {
                    mainWindow(sync: sync, controller: controller)
                        // A new sign-in, another workspace or the sample
                        // workspace starts a fresh window state.
                        .id(ObjectIdentifier(sync))
                        .environment(\.workspaceSwitcher, switcher)
                        // The Guide tab reads and turns on the agent through it.
                        .environment(inbox)
                } else {
                    loading
                }
            }
        }
        .macWindowMinimumSize()
        // Settings › General › Appearance on iOS. On macOS the app delegate
        // applies it to every window with `AppAppearance`.
        .preferredAppearance()
        // Notification and menu bar links (linui://inbox/<id>) go to the open
        // window instead of opening a second one. MainWindow selects the row.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        #if os(iOS)
            .onOpenSettings { showsSettings = true }
            .sheet(isPresented: $showsSettings) {
                SettingsView(session: inbox.session)
                    .environment(inbox)
                    .preferredAppearance()
            }
            .onChange(of: inbox.session.state) { (_: AuthSession.State, state: AuthSession.State) in
                if state == .signedOut {
                    showsSettings = false
                }
            }
        #endif
    }

    private var welcome: some View {
        let session = inbox.session
        return WelcomeView(
            notice: session.notice,
            isSigningIn: session.isSigningIn,
            canSignIn: session.canSignIn,
            signIn: { authenticate in
                Task { await session.signIn(authenticate: authenticate) }
            },
            browseSampleWorkspace: {
                session.browseSampleWorkspace()
            }
        )
        // The callback page forwards to com.pmdroid.linui://oauth/callback
        // when the sign-in window didn't capture the https redirect.
        .onOpenURL { (url: URL) in
            _ = session.receiveSignInCallback(url)
        }
    }

    private var loading: some View {
        ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinUITheme.window)
    }

    /// The sidebar header's workspace menu.
    private var switcher: WorkspaceSwitcher {
        let session = inbox.session
        return WorkspaceSwitcher(
            state: session.switcher,
            canAddWorkspace: session.canSignIn,
            isAddingWorkspace: session.isSigningIn,
            select: { session.select(workspaceID: $0) },
            browseSampleWorkspace: { session.browseSampleWorkspace() },
            addWorkspace: { authenticate in
                Task { await session.signIn(authenticate: authenticate) }
            }
        )
    }

    /// Signed in, everything Linear goes through the token store and cache
    /// of the workspace `inbox` polls, so the window never pairs one
    /// workspace's rows with another's token.
    @ViewBuilder
    private func mainWindow(sync: InboxSync, controller: InboxController) -> some View {
        let session = inbox.session
        if let workspace = inbox.workspace {
            MainWindow(
                sync: sync,
                identity: session.sidebarIdentity,
                controller: controller,
                replies: .linear(tokenStore: workspace.tokenStore),
                issues: .linear(
                    tokenStore: workspace.tokenStore,
                    restored: inbox.snapshot.map { Array($0.issues.values) } ?? [],
                    cache: workspace.cache
                ),
                reviews: github.map { ReviewQueueSync.live(
                    github: $0.tokenStore,
                    linear: workspace.tokenStore
                ) },
                rules: inbox.rules,
                triage: inbox.triage,
                ruleSuggestions: inbox.ruleSuggestions
            )
            .environment(inbox.guides)
            .keychainSaveBanner(session: session, github: github)
        } else {
            MainWindow(
                sync: sync,
                identity: session.sidebarIdentity,
                controller: controller,
                rules: inbox.rules,
                triage: inbox.triage,
                ruleSuggestions: inbox.ruleSuggestions
            )
            // Pull request diffs come from SamplePullRequest, not GitHub.
            .environment(\.reviewsUseSampleData, true)
        }
    }
}

struct WelcomeView: View {
    var notice: String?
    var isSigningIn = false
    var canSignIn = true
    /// Starts a sign-in that opens Linear through the closure it is given.
    var signIn: @MainActor (@escaping LinearSignInFlow.Authenticate) -> Void
    var browseSampleWorkspace: @MainActor () -> Void
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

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
                Button {
                    let web = webAuthenticationSession
                    signIn { authorization in
                        try await web.linearCallback(for: authorization)
                    }
                } label: {
                    if isSigningIn {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Waiting for Linear…")
                        }
                    } else {
                        Text("Sign in with Linear")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canSignIn)
                Button("Browse the sample workspace") {
                    browseSampleWorkspace()
                }
                .buttonStyle(.borderless)
                .disabled(isSigningIn)
            }
            .padding(.top, 8)
            Text("LinUI opens Linear in your browser to ask for access. It never sees your Linear password.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinUITheme.window)
    }
}

#Preview("Welcome") {
    WelcomeView(notice: "Sign-in was cancelled.", signIn: { _ in }, browseSampleWorkspace: {})
}

#Preview("Signing in") {
    WelcomeView(isSigningIn: true, canSignIn: false, signIn: { _ in }, browseSampleWorkspace: {})
}
