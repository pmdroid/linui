import AppKit
import LinearAPI
import LinUIFeatures
import SwiftUI

@main
struct LinUIApp: App {
    @State private var session: AuthSession
    /// scenePhase does not change when another app takes focus on macOS, so
    /// app activation also drives the fast and slow poll cadence.
    @State private var isAppActive = true

    init() {
        let client = OAuthTokenClient(
            clientID: OAuthClientConfig.placeholder.linearClientID,
            transport: URLSessionTransport()
        )
        let tokenStore = TokenStore(persistence: KeychainTokenPersistence(), client: client)
        _session = State(initialValue: AuthSession(tokenStore: tokenStore))
    }

    var body: some Scene {
        WindowGroup {
            RootView(session: session, isAppActive: isAppActive)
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
        }

        WindowGroup("Pull Request", for: PullRequestWindowRequest.self) { $request in
            if let request {
                PullRequestWindow(request: request)
            }
        }
        .defaultSize(width: 1280, height: 860)

        Settings {
            SettingsView(session: session)
        }
    }
}
