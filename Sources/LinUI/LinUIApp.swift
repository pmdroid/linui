import AppKit
import Foundation
import GitHubAPI
import LinearAPI
import LinUICore
import LinUIFeatures
import SwiftUI

@main
struct LinUIApp: App {
    @State private var session: AuthSession
    @State private var github: GitHubConnection
    @State private var notifier: InboxNotifier
    /// scenePhase does not change when another app takes focus on macOS, so
    /// app activation also drives the fast and slow poll cadence.
    @State private var isAppActive = true

    init() {
        let config = Self.oauthConfig()
        let client = OAuthTokenClient(
            clientID: config.linearClientID,
            transport: URLSessionTransport()
        )
        let tokenStore = TokenStore(persistence: KeychainTokenPersistence(), client: client)
        let cache = WorkspaceCacheSync(cache: SwiftDataWorkspaceCache())
        _session = State(initialValue: AuthSession(tokenStore: tokenStore, cache: cache))

        let githubClient = GitHubAuthClient(clientID: config.githubClientID, transport: URLSessionTransport())
        let githubStore = GitHubTokenStore(
            persistence: KeychainGitHubCredentialPersistence(),
            client: githubClient
        )
        let github = GitHubConnection(client: githubClient, tokenStore: githubStore)
        _github = State(initialValue: github)
        // GitHub state is app-wide: the main window and Settings both show it.
        Task { await github.run() }

        // Created here, before launch finishes, so the notification delegate
        // is in place when a banner click is what launched the app.
        let notifier = InboxNotifier { url in
            // Going through Launch Services reopens a window if all are closed.
            if !NSWorkspace.shared.open(url) {
                NSApp.activate()
            }
        }
        _notifier = State(initialValue: notifier)
        Task { await notifier.start() }
    }

    var body: some Scene {
        WindowGroup {
            RootView(session: session, isAppActive: isAppActive)
                .environment(github)
                .environment(notifier)
                .onReceive(NotificationCenter.default.publisher(
                    for: NSApplication.didBecomeActiveNotification
                )) { _ in
                    isAppActive = true
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: NSApplication.didResignActiveNotification
                )) { _ in
                    isAppActive = false
                }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Sign Out") {
                    Task { await session.signOut() }
                }
                .disabled(!session.canSignOut)
            }
            InboxCommands()
            InboxActionCommands()
        }

        Settings {
            SettingsView(session: session)
                .environment(github)
                .environment(notifier)
        }
    }

    /// `Scripts/build.sh` copies `Config/oauth.json` into the app bundle when
    /// it exists. Without it the checked-in placeholders are used, and
    /// sign-in explains that no client ID is configured.
    private static func oauthConfig() -> OAuthClientConfig {
        guard let url = Bundle.main.url(forResource: "oauth", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? OAuthClientConfig.load(from: data)
        else {
            return .placeholder
        }
        return config
    }
}
