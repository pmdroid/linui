import AppKit
import Foundation
import GitHubAPI
import LinearAPI
import LinUICore
import LinUIFeatures
import SwiftUI

@main
struct LinUIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var inbox: AppInbox
    @State private var github: GitHubConnection
    @State private var notifier: InboxNotifier

    init() {
        let config = Self.oauthConfig()
        let client = OAuthTokenClient(
            clientID: config.linearClientID,
            transport: URLSessionTransport()
        )
        let tokenStore = TokenStore(persistence: KeychainTokenPersistence(), client: client)
        let cache = WorkspaceCacheSync(cache: SwiftDataWorkspaceCache())
        let session = AuthSession(tokenStore: tokenStore, cache: cache)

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
            MainWindowScene.open(url)
        }
        _notifier = State(initialValue: notifier)
        Task { await notifier.start() }

        // Sign-in restore, polling and token refresh start here rather than in
        // the window, so they keep running after the window closes.
        let inbox = AppInbox(session: session, notifier: notifier)
        inbox.start()
        AppActivityObserver.shared.observe(inbox)
        _inbox = State(initialValue: inbox)
    }

    var body: some Scene {
        WindowGroup {
            RootView(inbox: inbox)
                .environment(github)
                .environment(notifier)
                .onAppear {
                    MainWindowScene.didOpen()
                }
                .onDisappear {
                    MainWindowScene.didClose()
                }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Sign Out") {
                    Task { await inbox.session.signOut() }
                }
                .disabled(!inbox.session.canSignOut)
            }
            InboxCommands()
            InboxActionCommands()
        }

        MenuBarExtra {
            MenuBarContent(inbox: inbox)
        } label: {
            MenuBarLabel(inbox: inbox)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(session: inbox.session)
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

/// Keeps LinUI running as a menu bar app when its last window closes.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }
}

/// The main window's Dock presence. With every inbox window closed, LinUI
/// leaves the Dock and the app switcher and lives in the menu bar; opening a
/// window brings both back.
@MainActor
enum MainWindowScene {
    private static var openCount = 0

    static func didOpen() {
        openCount += 1
        NSApp.setActivationPolicy(.regular)
    }

    static func didClose() {
        openCount = max(openCount - 1, 0)
        if openCount == 0 {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// Opens a `linui://inbox[/<id>]` link. Launch Services hands it to the
    /// open window, or to a new one when every window is closed, and the
    /// window selects the row.
    static func open(_ url: URL) {
        NSApp.setActivationPolicy(.regular)
        _ = NSWorkspace.shared.open(url)
        NSApp.activate()
    }
}

/// The popover's contents, with the window and AppKit actions it needs.
struct MenuBarContent: View {
    let inbox: AppInbox
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        MenuBarPopover(
            inbox: inbox,
            actions: MenuBarActions(
                openItem: { id in
                    MainWindowScene.open(InboxDeepLink.url(itemID: id))
                },
                openApp: {
                    MainWindowScene.open(InboxDeepLink.url(itemID: nil))
                },
                openSettings: {
                    NSApp.activate()
                    openSettings()
                },
                quit: {
                    NSApp.terminate(nil)
                }
            )
        )
    }
}

/// Tells the inbox whether LinUI is the active app, which picks the fast or
/// slow poll interval. `scenePhase` doesn't change when another app takes
/// focus on macOS, and every window may be closed, so this listens to AppKit.
@MainActor
final class AppActivityObserver {
    static let shared = AppActivityObserver()
    private var tokens: [any NSObjectProtocol] = []

    func observe(_ inbox: AppInbox) {
        guard tokens.isEmpty else {
            return
        }
        let center = NotificationCenter.default
        tokens = [
            center.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated { inbox.setAppActive(true) }
            },
            center.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated { inbox.setAppActive(false) }
            },
        ]
    }
}
