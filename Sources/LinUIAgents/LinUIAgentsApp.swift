import AppKit
import LinearAPI
import LinUIFeatures
import LinUIWindowSupport
import SwiftUI

@main
struct LinUIAgentsApp: App {
    @State private var session: AuthSession
    @State private var agents: AgentSessionsCenter
    @State private var windowSwitch = AppWindowSwitch(current: .agents)

    init() {
        let session = AuthSession(
            config: .fromBundle(),
            appCallback: LinearRedirect.agentsFallback
        )
        let agents = AgentSessionsCenter(session: session, loadsOverview: true)
        agents.start()
        _session = State(initialValue: session)
        _agents = State(initialValue: agents)
        Task { await session.run() }
    }

    var body: some Scene {
        Window("LinUI Agents", id: "agents") {
            AgentsWindowSwitchChrome(
                session: session,
                agents: agents,
                windowSwitch: windowSwitch,
                openIssue: Self.openIssue
            )
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            AppWindowSwitchCommands(windowSwitch)
        }
        .defaultSize(width: 1180, height: 720)
        .handlesExternalEvents(matching: ["*"])
    }

    private static func openIssue(_ url: URL, fallback: URL?) {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(withBundleIdentifier: AppIdentity.bundleID) else {
            if let fallback {
                _ = workspace.open(fallback)
            }
            return
        }
        workspace.open([url], withApplicationAt: app, configuration: .init()) { _, error in
            if error != nil, let fallback {
                _ = NSWorkspace.shared.open(fallback)
            }
        }
    }
}
