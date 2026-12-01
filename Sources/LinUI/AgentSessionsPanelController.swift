#if os(macOS)
    import AppKit
    import LinUICore
    import LinUIFeatures
    import SwiftUI

    /// Hosts the Agent sessions panel in a floating `NSPanel`, apart from the
    /// inbox window.
    ///
    /// The panel is non-activating: clicking it doesn't make LinUI the active
    /// app or take key status from the inbox window, except when the reply
    /// field needs the keyboard (`becomesKeyOnlyIfNeeded`). It is resizable,
    /// floats above other windows unless unpinned, and AppKit saves its
    /// frame under `frameAutosaveName`, so it reopens where it was left.
    @MainActor
    final class AgentSessionsPanelController: NSObject, AgentSessionsPanelPresenting, NSWindowDelegate {
        static let frameName = "LinUIAgentSessionsPanel"

        private let center: AgentSessionsCenter
        private let inbox: AppInbox
        private let environment: (AnyView) -> AnyView
        private var panel: NSPanel?

        /// - Parameter environment: adds the environment objects the panel's
        ///   views read.
        init(center: AgentSessionsCenter, inbox: AppInbox, environment: @escaping (AnyView) -> AnyView) {
            self.center = center
            self.inbox = inbox
            self.environment = environment
            super.init()
            center.presenter = self
        }

        var isPanelShown: Bool {
            panel?.isVisible == true
        }

        func showPanel() {
            let panel = panel ?? makePanel()
            self.panel = panel
            panel.orderFrontRegardless()
            center.panelVisibilityChanged(true)
        }

        func hidePanel() {
            panel?.orderOut(nil)
            center.panelVisibilityChanged(false)
        }

        func setKeepsPanelOnTop(_ onTop: Bool) {
            if let panel {
                apply(keepsOnTop: onTop, to: panel)
            }
        }

        private func apply(keepsOnTop: Bool, to panel: NSPanel) {
            panel.isFloatingPanel = keepsOnTop
            panel.level = keepsOnTop ? .floating : .normal
        }

        func windowWillClose(_: Notification) {
            center.panelVisibilityChanged(false)
        }

        private func makePanel() -> NSPanel {
            let panel = AgentSessionsNSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
                styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.title = "Agent Sessions"
            panel.titleVisibility = .hidden
            apply(keepsOnTop: center.keepsPanelOnTop, to: panel)
            panel.becomesKeyOnlyIfNeeded = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            panel.minSize = NSSize(width: 360, height: 420)
            panel.delegate = self
            let content = AgentSessionsPanel(center: center, inbox: inbox, actions: Self.actions)
            let hosting = NSHostingView(rootView: environment(AnyView(content)))
            // Only the minimum size: the ideal size would pin the panel's
            // size and stop it from resizing.
            hosting.sizingOptions = [.minSize]
            panel.contentView = hosting
            // Restores the saved frame; the first time, places the panel at
            // the right edge of the screen.
            if !panel.setFrameUsingName(Self.frameName) {
                placeAtRightEdge(panel)
            }
            panel.setFrameAutosaveName(Self.frameName)
            return panel
        }

        private static let actions = AgentSessionsPanelActions(
            openInbox: {
                MainWindowScene.open(InboxDeepLink.url(itemID: nil))
            },
            copy: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            },
            openSettings: {
                NSApp.activate()
                // The SwiftUI Settings scene answers this action.
                _ = NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        )

        private func placeAtRightEdge(_ panel: NSPanel) {
            guard let screen = NSScreen.main?.visibleFrame else {
                panel.center()
                return
            }
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 24, y: screen.maxY - size.height - 24))
        }
    }

    /// The panel: it takes the keyboard for the reply field, never becomes
    /// the main window, and closes with Escape.
    private final class AgentSessionsNSPanel: NSPanel {
        override var canBecomeKey: Bool {
            true
        }

        override var canBecomeMain: Bool {
            false
        }

        override func cancelOperation(_ sender: Any?) {
            performClose(sender)
        }
    }
#endif
