#if os(macOS)
    import AppKit
    import ApplicationServices
    import CoreGraphics
    import LinUICore

    /// Sends live-window keys to the target process and pointer events through WindowServer.
    @MainActor
    final class LiveInputPoster: LiveInputBackend {
        /// Windows already made their app's main window for this interaction.
        private var preparedWindows: Set<UInt32> = []
        private let cdp = LiveCDPDelivery()
        private var cursorRestorePending = false
        private var didWarpCursor = false

        private struct FocusReturn {
            let sourcePID: pid_t
            let deadline: ContinuousClock.Instant
        }

        private static var focusReturn: FocusReturn?
        private static let pointerEventTag: Int64 = 0x4C49_4E55_494C_4956

        static func isForwardedPointer(_ event: NSEvent) -> Bool {
            event.cgEvent?.getIntegerValueField(.eventSourceUserData) == pointerEventTag
        }

        static var isReturningFocus: Bool {
            guard let focusReturn, ContinuousClock.now < focusReturn.deadline else {
                return false
            }
            return NSWorkspace.shared.frontmostApplication?.processIdentifier == focusReturn.sourcePID
        }

        static func restoreFocus() {
            if isReturningFocus, !NSApp.isActive {
                NSApp.activate()
            }
        }

        func accessibilityTrusted() -> Bool {
            AXIsProcessTrusted()
        }

        func requestAccessibility() -> Bool {
            // The key's value; `kAXTrustedCheckOptionPrompt` is a global var
            // Swift 6 won't read from here.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }

        func post(_ event: LiveInputEvent, to target: LiveInputTarget) {
            if cdp.enqueueKey(for: target.windowID, post: { [weak self] in
                self?.postKey(event, to: target)
            }) {
                return
            }
            postKey(event, to: target)
        }

        private func postKey(_ event: LiveInputEvent, to target: LiveInputTarget) {
            prepareWindow(target)
            defer { Self.restoreFocus() }
            if let cgEvent = makeEvent(event) {
                if target.delivery == .raiseWindow {
                    raise(target, for: event)
                }
                cgEvent.postToPid(target.pid)
            }
        }

        func postPointer(
            _ event: LiveInputEvent,
            to target: LiveInputTarget,
            context: LiveInputTrace.Context
        ) {
            let before = diagnosticState()
            let selection = UserDefaults.standard.string(forKey: LiveInputTier.defaultsKey)
                .flatMap(LiveInputTier.init(rawValue:)) ?? .auto
            let enabled = UserDefaults.standard.bool(forKey: LiveCDPInput.enabledKey)
            let endpoint = enabled ? LiveCDPPointer.endpoint(for: target.pid) : nil
            var globalPoint: CGPoint?
            let decision = LiveInputRouter.route(selection, through: [
                .init(
                    id: .cdp,
                    canHandle: {
                        LiveCDPInput.rejection(
                            enabled: enabled, hasEndpoint: endpoint != nil,
                            selection: selection, delivery: target.delivery
                        )
                    },
                    post: {
                        guard let endpoint else { return .skipped("cdp-unsupported-app") }
                        self.cdp.enqueue(
                            event, to: target, context: context, endpoint: endpoint,
                            diagnosticState: self.diagnosticState
                        )
                        return .ok
                    }
                ),
                .init(
                    id: .hid,
                    canHandle: { event.windowPoint == nil ? "missing-window-point" : nil },
                    post: {
                        self.prepareWindow(target)
                        defer { Self.restoreFocus() }
                        return self.postHID(event, to: target, globalPoint: &globalPoint)
                    }
                ),
            ])
            // The CDP queue records the result after the browser replies.
            guard decision.tier != .cdp else { return }
            let record: @MainActor @Sendable () -> Void = { [globalPoint] in
                LiveInputTrace.shared.record(
                    event, context: context, globalPoint: globalPoint, tier: decision.tier,
                    result: decision.result, skips: decision.skips, before: before,
                    after: self.diagnosticState()
                )
            }
            if cursorRestorePending {
                DispatchQueue.main.async(execute: record)
            } else {
                record()
            }
        }

        func diagnosticState() -> String {
            let frontmost = NSWorkspace.shared.frontmostApplication
            let app = frontmost?.bundleIdentifier ?? frontmost?.localizedName ?? "—"
            return "app=\(app) cursor=\(LiveInputTrace.point(CGEvent(source: nil)?.location))"
        }

        private func prepareWindow(_ target: LiveInputTarget) {
            if preparedWindows.insert(target.windowID).inserted, let window = axWindow(for: target) {
                setMain(window)
            }
        }

        func endDelivery(to target: LiveInputTarget) {
            cdp.end(windowID: target.windowID)
            preparedWindows.remove(target.windowID)
        }

        private func postHID(
            _ input: LiveInputEvent,
            to target: LiveInputTarget,
            globalPoint: inout CGPoint?
        ) -> LiveInputResult {
            guard let windowPoint = input.windowPoint else {
                return .skipped("missing-window-point")
            }
            if target.delivery == .raiseWindow, shouldRaise(for: input) {
                // Check visibility before activation can switch Spaces. Disconnect while LinUI has focus.
                let check = pointerLocation(windowPoint, target: target, allowCovered: true)
                guard check.point != nil else {
                    return .skipped(check.reason)
                }
                guard prepareCursorForPointer() else {
                    return .failed("cursor-disconnect")
                }
                raise(target, for: input)
            }
            let check = pointerLocation(windowPoint, target: target)
            globalPoint = check.point
            guard let location = check.point, check.reason.isEmpty else {
                return .skipped(check.reason)
            }
            guard let event = makeEvent(input, pointerLocation: location) else {
                return .failed("event-creation")
            }
            guard prepareCursorForPointer() else {
                return .failed("cursor-disconnect")
            }
            guard CGWarpMouseCursorPosition(location) == .success else {
                return .failed("cursor-warp")
            }
            didWarpCursor = true
            Self.expectFocusReturn(from: target)
            event.setIntegerValueField(.eventSourceUserData, value: Self.pointerEventTag)
            event.post(tap: .cghidEventTap)
            return .ok
        }

        private func prepareCursorForPointer() -> Bool {
            if cursorRestorePending {
                return true
            }
            guard let cursor = CGEvent(source: nil)?.location,
                  CGAssociateMouseAndMouseCursorPosition(0) == .success
            else {
                return false
            }
            cursorRestorePending = true
            let windowsIgnoringMouse = NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents }
            for window in windowsIgnoringMouse {
                window.ignoresMouseEvents = true
            }
            // Let WindowServer process the HID post before restoring the cursor and hit testing.
            DispatchQueue.main.async {
                if self.didWarpCursor {
                    CGWarpMouseCursorPosition(cursor)
                    self.didWarpCursor = false
                }
                CGAssociateMouseAndMouseCursorPosition(1)
                for window in windowsIgnoringMouse {
                    window.ignoresMouseEvents = false
                }
                self.cursorRestorePending = false
            }
            return true
        }

        private func pointerLocation(
            _ windowPoint: CGPoint,
            target: LiveInputTarget,
            allowCovered: Bool = false
        ) -> (point: CGPoint?, reason: String) {
            guard let windows = CGWindowListCopyWindowInfo(
                      [.optionOnScreenOnly, .excludeDesktopElements],
                      kCGNullWindowID
                  ) as? [[String: Any]],
                  let source = windows.first(where: { $0["kCGWindowNumber"] as? UInt32 == target.windowID }),
                  source["kCGWindowOwnerPID"] as? pid_t == target.pid
            else {
                return (nil, "target-not-on-screen")
            }
            let mainDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
            let displays = NSScreen.screens.map {
                LiveStreamGeometry.flipped($0.frame, mainDisplayHeight: mainDisplayHeight)
            }
            guard let location = LiveStreamGeometry.pointerLocation(
                windowPoint,
                onScreenWindowBounds: Self.windowBounds(source),
                displayBounds: displays
            ) else {
                return (nil, "point-outside-window")
            }
            if allowCovered {
                return (location, "")
            }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let hit = windows.first { window in
                window["kCGWindowOwnerPID"] as? pid_t != ownPID
                    && Self.windowBounds(window)?.contains(location) == true
            }
            return (location, hit?["kCGWindowNumber"] as? UInt32 == target.windowID ? "" : "target-covered")
        }

        private static func windowBounds(_ window: [String: Any]) -> CGRect? {
            guard let bounds = window["kCGWindowBounds"] as? NSDictionary else {
                return nil
            }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }

        private static func expectFocusReturn(from target: LiveInputTarget) {
            // WindowServer can activate the source after the HID post returns.
            // AppActivityObserver handles that notification as soon as it arrives.
            if NSApp.isActive {
                focusReturn = FocusReturn(sourcePID: target.pid, deadline: .now + .milliseconds(250))
            }
        }

        /// The window's top-left corner right now, in case it moved since
        /// the last listing.
        private func currentOrigin(of windowID: UInt32) -> CGPoint? {
            guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowID))
                as? [[String: Any]],
                let window = list.first
            else {
                return nil
            }
            return Self.windowBounds(window)?.origin
        }

        // MARK: Raise fallback

        private func shouldRaise(for event: LiveInputEvent) -> Bool {
            switch event.kind {
            case .mouseDown, .scroll, .keyDown:
                true
            default:
                false
            }
        }

        private func raise(_ target: LiveInputTarget, for event: LiveInputEvent) {
            guard shouldRaise(for: event) else {
                return
            }
            Self.expectFocusReturn(from: target)
            if let window = axWindow(for: target) {
                _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
                setMain(window)
            }
            if let app = NSRunningApplication(processIdentifier: target.pid), !app.isActive {
                NSApp.yieldActivation(to: app)
                _ = app.activate(from: .current, options: [])
            }
        }
    }

    // MARK: Accessibility

    extension LiveInputPoster {
        private func setMain(_ window: AXUIElement) {
            _ = AXUIElementSetAttributeValue(window, "AXMain" as CFString, NSNumber(value: true))
        }

        /// The app's Accessibility window at the target's frame. Accessibility
        /// positions use the same top-left global space as CoreGraphics.
        private func axWindow(for target: LiveInputTarget) -> AXUIElement? {
            let app = AXUIElementCreateApplication(target.pid)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &value) == .success,
                  let windows = value as? [AXUIElement]
            else {
                return nil
            }
            let frame = CGRect(
                origin: currentOrigin(of: target.windowID) ?? target.frame.origin,
                size: target.frame.size
            )
            return windows.first { window in
                guard let position = Self.point(window, "AXPosition"),
                      let size = Self.size(window, "AXSize")
                else {
                    return false
                }
                return abs(position.x - frame.minX) < 2 && abs(position.y - frame.minY) < 2
                    && abs(size.width - frame.width) < 2 && abs(size.height - frame.height) < 2
            } ?? windows.first
        }

        private static func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXValueGetTypeID()
            else {
                return nil
            }
            var point = CGPoint.zero
            // swiftlint:disable:next force_cast
            return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
        }

        private static func size(_ element: AXUIElement, _ attribute: String) -> CGSize? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXValueGetTypeID()
            else {
                return nil
            }
            var size = CGSize.zero
            // swiftlint:disable:next force_cast
            return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
        }
    }
#endif
