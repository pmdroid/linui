#if os(macOS)
    import AppKit
    import Foundation
    import LinUICore
    import LinUIFeatures
    import SwiftUI

    /// Keeps LinUI running as a menu bar app when its last window closes, and
    /// applies the Appearance setting before the first window draws.
    final class AppDelegate: NSObject, NSApplicationDelegate {
        func applicationWillFinishLaunching(_: Notification) {
            MainActor.assumeIsolated {
                AppAppearance.shared.start()
            }
        }

        func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
            false
        }
    }

    /// The main window's Dock presence. With every inbox and pull request
    /// window closed, LinUI leaves the Dock and the app switcher and lives in
    /// the menu bar; opening a window brings both back.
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
        let agentSessions: AgentSessionsCenter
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
                    },
                    toggleAgentSessions: {
                        agentSessions.togglePanel()
                    }
                ),
                agentSessions: agentSessions
            )
        }
    }

    /// Tells the inbox whether LinUI is the active app, which picks the fast or
    /// slow poll interval, and the Live windows panel, which captures only
    /// while LinUI is active. `scenePhase` doesn't change when another app takes
    /// focus on macOS, and every window may be closed, so this listens to AppKit.
    @MainActor
    final class AppActivityObserver {
        static let shared = AppActivityObserver()
        private var tokens: [any NSObjectProtocol] = []

        func observe(_ inbox: AppInbox, liveWindows: LiveWindowsController) {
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
                    MainActor.assumeIsolated {
                        inbox.setAppActive(true)
                        liveWindows.setAppActive(true)
                    }
                },
                center.addObserver(
                    forName: NSApplication.didResignActiveNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    MainActor.assumeIsolated {
                        inbox.setAppActive(false)
                        if LiveInputPoster.isReturningFocus {
                            LiveInputPoster.restoreFocus()
                        } else {
                            liveWindows.setAppActive(false)
                        }
                    }
                },
            ]
        }
    }

    /// Keeps the Agent sessions panel's controller alive for the app's
    /// lifetime; the center holds it weakly.
    @MainActor
    enum AgentSessionsPanelHost {
        private static var controller: AgentSessionsPanelController?

        static func install(center: AgentSessionsCenter, inbox: AppInbox, linkOpener: LinkOpener) {
            guard controller == nil else {
                return
            }
            controller = AgentSessionsPanelController(center: center, inbox: inbox) { view in
                AnyView(view.environment(center).linkOpener(linkOpener))
            }
        }
    }
#endif
