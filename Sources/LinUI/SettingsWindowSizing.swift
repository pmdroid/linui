#if os(macOS)
    import AppKit
    import LinUICore
    import SwiftUI

    /// Sizes the Settings window (PAS-3081). Every tab gets the same height:
    /// the one the user last resized the window to, never taller than the
    /// visible frame of the screen the window is on. Tabs taller than that
    /// scroll inside their grouped `Form` instead of growing the window off
    /// the bottom of the display.
    struct SettingsWindowSizing: ViewModifier {
        @AppStorage(SettingsWindowLayout.heightKey)
        private var storedHeight = SettingsWindowLayout.defaultHeight
        @State private var layout: SettingsWindowLayout

        init() {
            // Until the window is on screen: the main screen, or room for the
            // default height when there is none.
            let fallback = SettingsWindowLayout.defaultHeight + SettingsWindowLayout.fallbackChromeHeight
            let visible = NSScreen.main.map { Double($0.visibleFrame.height) } ?? fallback
            _layout = State(initialValue: SettingsWindowLayout(visibleHeight: visible))
        }

        func body(content: Content) -> some View {
            content
                .frame(
                    minHeight: SettingsWindowLayout.minHeight,
                    idealHeight: layout.height(stored: storedHeight),
                    maxHeight: layout.maxHeight
                )
                .background(
                    SettingsWindowObserver(
                        onLayout: { (newLayout: SettingsWindowLayout) in
                            if newLayout != layout {
                                layout = newLayout
                            }
                        },
                        onUserResize: { (height: Double) in
                            storedHeight = height
                        }
                    )
                )
        }
    }

    extension View {
        /// Caps the Settings window to the screen and remembers its height.
        func settingsWindowSizing() -> some View {
            modifier(SettingsWindowSizing())
        }
    }

    /// Watches the window it's in: which screen it's on, so the height cap
    /// follows that screen, and the end of a resize by the user, so the
    /// next Settings window opens at that height.
    private struct SettingsWindowObserver: NSViewRepresentable {
        let onLayout: (SettingsWindowLayout) -> Void
        let onUserResize: (Double) -> Void

        func makeNSView(context _: Context) -> SettingsWindowObserverView {
            let view = SettingsWindowObserverView()
            view.onLayout = onLayout
            view.onUserResize = onUserResize
            return view
        }

        func updateNSView(_ view: SettingsWindowObserverView, context _: Context) {
            view.onLayout = onLayout
            view.onUserResize = onUserResize
        }
    }

    final class SettingsWindowObserverView: NSView {
        var onLayout: (SettingsWindowLayout) -> Void = { _ in }
        var onUserResize: (Double) -> Void = { _ in }
        private weak var observed: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            if let observed {
                center.removeObserver(self, name: nil, object: observed)
            }
            observed = window
            guard let window else {
                return
            }
            center.addObserver(
                self,
                selector: #selector(screenDidChange),
                name: NSWindow.didChangeScreenNotification,
                object: window
            )
            center.addObserver(
                self,
                selector: #selector(liveResizeDidEnd),
                name: NSWindow.didEndLiveResizeNotification,
                object: window
            )
            // Not during SwiftUI's update of this view: it sets state.
            Task { @MainActor [weak self] in
                self?.fitToScreen()
            }
        }

        @objc private func screenDidChange(_: Notification) {
            fitToScreen()
        }

        @objc private func liveResizeDidEnd(_: Notification) {
            guard let window else {
                return
            }
            onUserResize(Double(window.contentLayoutRect.height))
        }

        /// Reports the cap for the window's screen and, when the window is
        /// already taller than that screen's visible frame, shrinks it and
        /// moves it so its top and bottom are on screen.
        private func fitToScreen() {
            guard let window, let screen = window.screen ?? NSScreen.main else {
                return
            }
            let visible = screen.visibleFrame
            let chrome = window.frame.height - window.contentLayoutRect.height
            onLayout(SettingsWindowLayout(
                visibleHeight: Double(visible.height),
                chromeHeight: chrome > 0 ? Double(chrome) : SettingsWindowLayout.fallbackChromeHeight
            ))
            let clamped = SettingsWindowLayout.clamp(
                frameMinY: Double(window.frame.minY),
                frameHeight: Double(window.frame.height),
                visibleMinY: Double(visible.minY),
                visibleHeight: Double(visible.height)
            )
            var frame = window.frame
            let minY = CGFloat(clamped.minY)
            let height = CGFloat(clamped.height)
            if frame.minY != minY || frame.height != height {
                frame.origin.y = minY
                frame.size.height = height
                window.setFrame(frame, display: true)
            }
        }
    }
#endif
