import LinearAPI
import LinUIFeatures
import SwiftUI

@main
struct LinUIApp: App {
    @State private var session: AuthSession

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
            RootView(session: session)
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Sign Out") {
                    Task { await session.signOut() }
                }
                .disabled(!session.canSignOut)
            }
        }
    }
}
