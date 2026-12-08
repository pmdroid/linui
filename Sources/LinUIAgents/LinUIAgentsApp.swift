import AppKit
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
            AgentsRootView(session: session, openIssue: Self.openIssue)
        }
        .defaultSize(width: 1180, height: 720)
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
