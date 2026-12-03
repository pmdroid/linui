#if os(macOS)
    import AppKit
    import LinUICore
    import LinUIFeatures
    import Observation
    import SwiftUI

    /// The floating windows of popped-out live pictures: one always-on-top,
    /// resizable `NSPanel` per app, at the opacity the user set, on every
    /// Space. It doesn't activate LinUI when clicked, but takes keys while
    /// interacting, so typing reaches the source app from any app.
    ///
    /// It tells `LiveWindowsController` when each is visible (not covered,
    /// minimized or on another Space): a popped-out picture captures only
    /// then, whether or not the panel is open or LinUI active. Holding ⌥
    /// alone makes every overlay click-through. Closing one snaps it back.
    @MainActor
    final class LiveOverlayPanels: NSObject, NSWindowDelegate {
        private let liveWindows: LiveWindowsController
        private let frames: LiveWindowFrames
        private var panels: [String: NSPanel] = [:]
        private var occlusionObservers: [String: any NSObjectProtocol] = [:]
        private var modifierTimer: Timer?

        init(liveWindows: LiveWindowsController, frames: LiveWindowFrames) {
            self.liveWindows = liveWindows
            self.frames = frames
        }

        /// Opens, updates and closes overlays as the controller changes.
        func start() {
            withObservationTracking {
                sync()
            } onChange: {
                // The app keeps this for its lifetime.
                Task { @MainActor in
                    self.start()
                }
            }
        }

        private func sync() {
            let wanted = liveWindows.overlayTileIDs
            for id in panels.keys where !wanted.contains(id) {
                close(id)
            }
            for id in wanted {
                let panel = panels[id] ?? open(id)
                let opacity = CGFloat(liveWindows.layout.opacity(for: id))
                if panel.alphaValue != opacity {
                    panel.alphaValue = opacity
                }
            }
            updateModifierTimer()
        }

        private func open(_ id: String) -> NSPanel {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 440),
                styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            let title = liveWindows.watchedApps.first { $0.id == id }?.title ?? "Live window"
            panel.title = "\(title) · Live window"
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.becomesKeyOnlyIfNeeded = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentMinSize = NSSize(width: 420, height: 240)
            panel.contentView = NSHostingView(rootView: AnyView(
                LiveWindowOverlayView(tileID: id, liveWindows: liveWindows)
                    .environment(frames)
                    .environment(\.liveInputLayer, .appKit)
                    .environment(\.livePictureLayer, .metal)
            ))
            panel.delegate = self
            let autosaveName = "LiveWindowOverlay.\(id)"
            if !panel.setFrameUsingName(autosaveName) {
                panel.center()
            }
            _ = panel.setFrameAutosaveName(autosaveName)
            panels[id] = panel
            occlusionObservers[id] = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: panel,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    self.reportVisibility(id)
                }
            }
            panel.orderFrontRegardless()
            reportVisibility(id)
            return panel
        }

        private func close(_ id: String) {
            guard let panel = panels.removeValue(forKey: id) else {
                return
            }
            if let observer = occlusionObservers.removeValue(forKey: id) {
                NotificationCenter.default.removeObserver(observer)
            }
            panel.delegate = nil
            panel.orderOut(nil)
            panel.close()
            liveWindows.setOverlayVisible(false, tileID: id)
        }

        private func reportVisibility(_ id: String) {
            guard let panel = panels[id] else {
                return
            }
            let visible = panel.isVisible && panel.occlusionState.contains(.visible)
            liveWindows.setOverlayVisible(visible, tileID: id)
        }

        /// The close button: back into the panel.
        func windowWillClose(_ notification: Notification) {
            guard let panel = notification.object as? NSPanel,
                  let id = panels.first(where: { $0.value === panel })?.key
            else {
                return
            }
            liveWindows.snapBack(tileID: id)
        }

        // MARK: Click-through

        /// Polls the modifier keys while an overlay is open: a global
        /// monitor for them would need Accessibility, which watching alone
        /// never asks for.
        private func updateModifierTimer() {
            guard !panels.isEmpty else {
                modifierTimer?.invalidate()
                modifierTimer = nil
                return
            }
            guard modifierTimer == nil else {
                return
            }
            modifierTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    self.applyClickThrough()
                }
            }
        }

        private func applyClickThrough() {
            let optionOnly = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask) == .option
            for panel in panels.values where panel.ignoresMouseEvents != optionOnly {
                panel.ignoresMouseEvents = optionOnly
            }
        }
    }
#endif
