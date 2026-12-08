import LinearAPI
import LinUIFeatures
import SwiftUI

@main
struct LinUIAgentsApp: App {
    @State private var session: AuthSession

    init() {
        let session = AuthSession(
            config: .fromBundle(),
            appCallback: LinearRedirect.agentsFallback
        )
        _session = State(initialValue: session)
        Task { await session.run() }
    }

    var body: some Scene {
        Window("LinUI Agents", id: "agents") {
            AgentsRootView(session: session)
        }
        .defaultSize(width: 1180, height: 720)
    }
}
