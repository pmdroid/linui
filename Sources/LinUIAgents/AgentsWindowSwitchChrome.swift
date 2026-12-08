import LinUICore
import LinUIFeatures
import LinUIWindowSupport
import SwiftUI

struct AgentsWindowSwitchChrome: View {
    let session: AuthSession
    let agents: AgentSessionsCenter
    let windowSwitch: AppWindowSwitch
    let openIssue: (URL, URL?) -> Void
    @State private var inboxSync: InboxSync?
    @State private var isAppActive = false

    var body: some View {
        let root = AgentsRootView(
            session: session,
            agents: agents,
            titleBar: windowSwitch.titleBar(
                inboxUnread: MenuBarFeed.unreadCount(inboxSync?.items ?? []),
                agentsAwaitingInput: agents.linear?.awaitingInputCount ?? 0
            ),
            openIssue: openIssue
        )
        windowSwitch.receive(in: root, onActivity: updateActivity)
            .onChange(of: session.inboxScope, initial: true) { _, scope in
                startInbox(for: scope)
            }
            .onDisappear {
                inboxSync?.stop()
                inboxSync = nil
            }
    }

    private func startInbox(for scope: AuthSession.InboxScope) {
        inboxSync?.stop()
        switch scope {
        case .none:
            inboxSync = nil
        case .sample:
            inboxSync = .sample()
        case let .workspace(id):
            inboxSync = session.workspaces.workspace(id).map { .linear(tokenStore: $0.tokenStore) }
        }
        inboxSync?.start(configuration: .default, activity: isAppActive ? .active : .inactive)
    }

    private func updateActivity(_ active: Bool) {
        isAppActive = active
        agents.setAppActive(active)
        inboxSync?.setActivity(active ? .active : .inactive)
    }
}
