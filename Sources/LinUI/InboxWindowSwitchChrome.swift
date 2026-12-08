#if os(macOS)
    import LinUICore
    import LinUIFeatures
    import LinUIWindowSupport
    import SwiftUI

    struct InboxWindowSwitchChrome: ViewModifier {
        let windowSwitch: AppWindowSwitch
        let inbox: AppInbox
        let agents: AgentSessionsCenter

        func body(content: Content) -> some View {
            windowSwitch.receive(in: content, onActivity: agents.setAppActive)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        windowSwitch.titleBar(
                            inboxUnread: MenuBarFeed.unreadCount(inbox.controller?.items ?? []),
                            agentsAwaitingInput: agents.linear?.awaitingInputCount ?? 0
                        )
                    }
                }
        }
    }
#endif
