import LinearAPI
import LinUIFeatures
import SwiftUI

@main
struct LinUIAgentsApp: App {
    @State private var session: AuthSession
    @Environment(\.scenePhase) private var scenePhase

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
                .task(id: scenePhase) {
                    if scenePhase == .active {
                        await session.reloadWorkspaces()
                    }
                }
        }
        .defaultSize(width: 900, height: 600)
    }
}
