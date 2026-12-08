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
    @State private var pendingDeepLink: URL?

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
                        .environment(\.workspaceSwitcher, WorkspaceSwitcher(session: inbox.session))
                        .environment(inbox)
                        .environment(\.inboxDeepLink, deepLink)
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
        .onOpenURL(perform: receive)
        .onChange(of: inbox.session.state) {
            selectIssueWorkspace()
        }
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
    }

    private func receive(_ url: URL) {
        if case .item? = InboxDeepLink.target(from: url) {
            pendingDeepLink = url
        } else if IssueDeepLink(url: url) != nil {
            pendingDeepLink = url
            selectIssueWorkspace()
        } else {
            _ = inbox.session.receiveSignInCallback(url)
        }
    }

    private func selectIssueWorkspace() {
        let session = inbox.session
        guard session.state != .restoring,
              let pendingDeepLink,
              let workspaceID = IssueDeepLink(url: pendingDeepLink)?.workspaceID
        else { return }
        if workspaceID == LinearAccount.sample.workspaceID {
            if session.state != .sampleWorkspace {
                session.browseSampleWorkspace()
            }
        } else if session.inboxScope != .workspace(workspaceID) {
            session.select(workspaceID: workspaceID)
        }
    }

    private var deepLink: Binding<URL?> {
        Binding {
            let session = inbox.session
            // Wait for AppInbox to install the new workspace's store.
            let installed: AuthSession.InboxScope = inbox.workspace.map { .workspace($0.id) } ?? .sample
            guard installed == session.inboxScope, let pendingDeepLink else { return nil }
            if let workspaceID = IssueDeepLink(url: pendingDeepLink)?.workspaceID {
                if workspaceID == LinearAccount.sample.workspaceID, installed != .sample {
                    return nil
                }
                if session.workspaces.workspace(workspaceID) != nil, installed != .workspace(workspaceID) {
                    return nil
                }
            }
            return pendingDeepLink
        } set: { pendingDeepLink = $0 }
    }

    private var loading: some View {
        ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinUITheme.window)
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
                reviews: inbox.reviewSync,
                rules: inbox.rules,
                ruleSuggestions: inbox.ruleSuggestions,
                workspaceID: workspace.id
            )
            .environment(inbox.reviewBadges)
            .keychainSaveBanner(session: session, github: github)
        } else {
            MainWindow(
                sync: sync,
                identity: session.sidebarIdentity,
                controller: controller,
                rules: inbox.rules,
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
    var showsAgents = false
    /// Starts a sign-in that opens Linear through the closure it is given.
    var signIn: @MainActor (@escaping LinearSignInFlow.Authenticate) -> Void
    var browseSampleWorkspace: @MainActor () -> Void
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "tray.full")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(LinUITheme.accent)
            Text(showsAgents ? "Welcome to LinUI Agents" : "Welcome to LinUI")
                .font(.largeTitle.weight(.semibold))
            if !showsAgents {
                Text("Your Linear inbox, one list per project.")
                    .foregroundStyle(.secondary)
            }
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
