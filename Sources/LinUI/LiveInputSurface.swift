#if os(macOS)
    import AppKit
    import LinUICore
    import LinUIFeatures
    import SwiftUI

    extension LiveInputLayer {
        /// The AppKit view laid over every live picture.
        static let appKit = LiveInputLayer(
            copyDiagnostics: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            },
            { context in
                AnyView(LiveInputSurface(context: context))
            }
        )
    }

    /// Takes clicks, drags, scrolls, pinches and keys over a live picture and
    /// hands them to `LiveWindowsController`, which maps and sends them.
    private struct LiveInputSurface: NSViewRepresentable {
        let context: LiveInputLayer.Context

        func makeNSView(context _: Context) -> LiveInputView {
            let view = LiveInputView()
            view.configure(context)
            return view
        }

        func updateNSView(_ view: LiveInputView, context _: Context) {
            view.configure(context)
        }

        static func dismantleNSView(_ view: LiveInputView, coordinator _: ()) {
            view.pictureWentAway()
        }
    }

    /// While its tile is interacted with it is the window's first responder:
    /// keys go to the source app, Esc releases. It has no input context, so
    /// LinUI's input method doesn't compose text: the raw key goes to the
    /// source app, whose own input method (IME, dead keys) does.
    final class LiveInputView: NSView {
        private var tileID = ""
        private var geometry: LiveStreamGeometry?
        private weak var liveWindows: LiveWindowsController?
        private var trackingArea: NSTrackingArea?
        private weak var observedWindow: NSWindow?

        func configure(_ context: LiveInputLayer.Context) {
            tileID = context.tileID
            geometry = context.geometry
            liveWindows = context.liveWindows
            if !isInteracting, window?.firstResponder === self {
                window?.makeFirstResponder(nil)
            }
        }

        /// The picture went away (tile hidden, collapsed, popped out).
        func pictureWentAway() {
            if isInteracting {
                liveWindows?.endInteraction(tileID: tileID)
            }
        }

        private var isInteracting: Bool {
            liveWindows?.interactingTileID == tileID
        }

        override var isFlipped: Bool {
            true
        }

        override var acceptsFirstResponder: Bool {
            true
        }

        override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
            true
        }

        override var inputContext: NSTextInputContext? {
            nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            if let observedWindow {
                center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: observedWindow)
            }
            observedWindow = window
            if let window {
                center.addObserver(
                    self,
                    selector: #selector(windowDidResignKey),
                    name: NSWindow.didResignKeyNotification,
                    object: window
                )
            }
        }

        @objc private func windowDidResignKey(_: Notification) {
            if isInteracting, !LiveInputPoster.isReturningFocus {
                liveWindows?.endInteraction(tileID: tileID)
            }
        }

        override func resignFirstResponder() -> Bool {
            if isInteracting, !LiveInputPoster.isReturningFocus {
                liveWindows?.endInteraction(tileID: tileID)
            }
            return true
        }

        // MARK: Mouse

        override func mouseDown(with event: NSEvent) {
            press(event, button: .left)
        }

        override func rightMouseDown(with event: NSEvent) {
            press(event, button: .right)
        }

        override func otherMouseDown(with event: NSEvent) {
            press(event, button: .other(event.buttonNumber))
        }

        override func mouseUp(with event: NSEvent) {
            send(.mouseUp(.left), event)
        }

        override func rightMouseUp(with event: NSEvent) {
            send(.mouseUp(.right), event)
        }

        override func otherMouseUp(with event: NSEvent) {
            send(.mouseUp(.other(event.buttonNumber)), event)
        }

        override func mouseDragged(with event: NSEvent) {
            send(.mouseDragged(.left), event)
        }

        override func rightMouseDragged(with event: NSEvent) {
            send(.mouseDragged(.right), event)
        }

        override func otherMouseDragged(with event: NSEvent) {
            send(.mouseDragged(.other(event.buttonNumber)), event)
        }

        override func mouseMoved(with event: NSEvent) {
            if isInteracting {
                send(.mouseMoved, event)
            }
        }

        /// A press on a picture that isn't interacted with starts interacting
        /// (or explains Accessibility, or brings the app forward), and is
        /// sent on when interacting started.
        private func press(_ event: NSEvent, button: LiveMouseButton) {
            guard !LiveInputPoster.isForwardedPointer(event), let liveWindows else {
                return
            }
            if !isInteracting {
                guard liveWindows.beginInteraction(tileID: tileID) == .interacting else {
                    return
                }
            }
            if window?.firstResponder !== self {
                window?.makeFirstResponder(self)
            }
            send(.mouseDown(button), event)
        }

        private func send(_ kind: LiveInputEvent.Kind, _ event: NSEvent) {
            guard isInteracting, !LiveInputPoster.isForwardedPointer(event), let liveWindows,
                  let geometry
            else {
                return
            }
            liveWindows.send(
                kind,
                at: convert(event.locationInWindow, from: nil),
                in: geometry,
                clickCount: event.clickCount,
                flags: Self.flags(event),
                tileID: tileID
            )
        }

        // MARK: Scroll and pinch

        /// Interacting: scrolls the window. Otherwise: pans a zoomed picture.
        override func scrollWheel(with event: NSEvent) {
            guard !LiveInputPoster.isForwardedPointer(event), let liveWindows else {
                return
            }
            if isInteracting, let geometry {
                let scroll = LiveScroll(
                    deltaX: Double(event.scrollingDeltaX),
                    deltaY: Double(event.scrollingDeltaY),
                    isPrecise: event.hasPreciseScrollingDeltas,
                    phase: event.phase.rawValue,
                    momentumPhase: event.momentumPhase.rawValue
                )
                liveWindows.send(
                    .scroll(scroll),
                    at: convert(event.locationInWindow, from: nil),
                    in: geometry,
                    flags: Self.flags(event),
                    tileID: tileID
                )
                return
            }
            let lines = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            liveWindows.pan(
                tileID: tileID,
                byX: -Double(event.scrollingDeltaX) * lines,
                y: -Double(event.scrollingDeltaY) * lines
            )
        }

        override func magnify(with event: NSEvent) {
            liveWindows?.zoom(
                by: 1 + Double(event.magnification),
                tileID: tileID,
                anchor: convert(event.locationInWindow, from: nil)
            )
        }

        // MARK: Keys

        override func keyDown(with event: NSEvent) {
            guard isInteracting, let liveWindows else {
                super.keyDown(with: event)
                return
            }
            if event.keyCode == LiveKey.escapeKeyCode, !event.modifierFlags.contains(.shift) {
                liveWindows.endInteraction(tileID: tileID)
                window?.makeFirstResponder(nil)
                return
            }
            liveWindows.send(.keyDown(Self.key(event)), flags: Self.flags(event), tileID: tileID)
        }

        override func keyUp(with event: NSEvent) {
            guard isInteracting, let liveWindows else {
                super.keyUp(with: event)
                return
            }
            if event.keyCode == LiveKey.escapeKeyCode, !event.modifierFlags.contains(.shift) {
                return
            }
            liveWindows.send(.keyUp(Self.key(event)), flags: Self.flags(event), tileID: tileID)
        }

        override func flagsChanged(with event: NSEvent) {
            guard isInteracting, let liveWindows else {
                super.flagsChanged(with: event)
                return
            }
            liveWindows.send(.flagsChanged(keyCode: event.keyCode), flags: Self.flags(event), tileID: tileID)
        }

        /// ⌘ shortcuts go to the source app while interacting (⌘C copies
        /// there, ⌘W closes its tab), except ⌘Q, which still quits LinUI.
        /// AppKit sends no key up for them, so one is sent right after.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard isInteracting, window?.firstResponder === self, let liveWindows else {
                return super.performKeyEquivalent(with: event)
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "q" {
                return super.performKeyEquivalent(with: event)
            }
            let key = Self.key(event)
            liveWindows.send(.keyDown(key), flags: Self.flags(event), tileID: tileID)
            liveWindows.send(.keyUp(key), flags: Self.flags(event), tileID: tileID)
            return true
        }

        private static func key(_ event: NSEvent) -> LiveKey {
            LiveKey(keyCode: event.keyCode, characters: event.characters ?? "", isRepeat: event.isARepeat)
        }

        /// `NSEvent.ModifierFlags` and `CGEventFlags` share their bits.
        private static func flags(_ event: NSEvent) -> UInt64 {
            UInt64(event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
        }
    }
#endif
