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
            if !preparedWindows.contains(target.windowID) {
                preparedWindows.insert(target.windowID)
                // Its app's main window, so keys reach it, without
                // activating the app.
                if let window = axWindow(for: target) {
                    setMain(window)
                }
            }
            defer { Self.restoreFocus() }
            if event.isMouse {
                postPointer(event, to: target)
            } else if let cgEvent = makeEvent(event) {
                if target.delivery == .raiseWindow {
                    raise(target, for: event)
                }
                cgEvent.postToPid(target.pid)
            }
        }

        func endDelivery(to target: LiveInputTarget) {
            preparedWindows.remove(target.windowID)
        }

        private func postPointer(_ input: LiveInputEvent, to target: LiveInputTarget) {
            guard let windowPoint = input.windowPoint else {
                return
            }
            if target.delivery == .raiseWindow, shouldRaise(for: input) {
                // Check visibility before activation can switch Spaces. Disconnect while LinUI has focus.
                guard pointerLocation(windowPoint, target: target, allowCovered: true) != nil,
                      prepareCursorForPointer()
                else {
                    return
                }
                raise(target, for: input)
            }
            guard let location = pointerLocation(windowPoint, target: target),
                  let event = makeEvent(input, pointerLocation: location),
                  prepareCursorForPointer(),
                  CGWarpMouseCursorPosition(location) == .success
            else {
                return
            }
            didWarpCursor = true
            Self.expectFocusReturn(from: target)
            event.setIntegerValueField(.eventSourceUserData, value: Self.pointerEventTag)
            event.post(tap: .cghidEventTap)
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
        ) -> CGPoint? {
            guard let windows = CGWindowListCopyWindowInfo(
                      [.optionOnScreenOnly, .excludeDesktopElements],
                      kCGNullWindowID
                  ) as? [[String: Any]],
                  let source = windows.first(where: { $0["kCGWindowNumber"] as? UInt32 == target.windowID }),
                  source["kCGWindowOwnerPID"] as? pid_t == target.pid
            else {
                return nil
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
                return nil
            }
            if allowCovered {
                return location
            }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let hit = windows.first { window in
                window["kCGWindowOwnerPID"] as? pid_t != ownPID
                    && Self.windowBounds(window)?.contains(location) == true
            }
            return hit?["kCGWindowNumber"] as? UInt32 == target.windowID ? location : nil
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

        // MARK: Events

        private func makeEvent(_ event: LiveInputEvent, pointerLocation: CGPoint? = nil) -> CGEvent? {
            let flags = CGEventFlags(rawValue: event.flags)
            switch event.kind {
            case let .keyDown(key):
                return keyEvent(key, down: true, flags: flags)
            case let .keyUp(key):
                return keyEvent(key, down: false, flags: flags)
            case let .flagsChanged(keyCode):
                let cgEvent = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: true)
                cgEvent?.type = .flagsChanged
                cgEvent?.flags = flags
                return cgEvent
            default:
                break
            }
            guard let location = pointerLocation else {
                return nil
            }
            let cgEvent: CGEvent? = if case let .scroll(scroll) = event.kind {
                scrollEvent(scroll, at: location)
            } else {
                mouseEvent(event.kind, at: location, clickCount: event.clickCount)
            }
            cgEvent?.flags = flags
            return cgEvent
        }

        private func keyEvent(_ key: LiveKey, down: Bool, flags: CGEventFlags) -> CGEvent? {
            let cgEvent = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key.keyCode), keyDown: down)
            cgEvent?.flags = flags
            let text = Array(key.characters.utf16)
            if !text.isEmpty {
                cgEvent?.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text)
            }
            if key.isRepeat {
                cgEvent?.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
            }
            return cgEvent
        }

        private func mouseEvent(
            _ kind: LiveInputEvent.Kind,
            at location: CGPoint,
            clickCount: Int
        ) -> CGEvent? {
            let type: CGEventType
            let button: CGMouseButton
            switch kind {
            case let .mouseDown(pressed):
                button = Self.cgButton(pressed)
                type = button == .left ? .leftMouseDown : button == .right ? .rightMouseDown : .otherMouseDown
            case let .mouseUp(pressed):
                button = Self.cgButton(pressed)
                type = button == .left ? .leftMouseUp : button == .right ? .rightMouseUp : .otherMouseUp
            case let .mouseDragged(pressed):
                button = Self.cgButton(pressed)
                type = button == .left ? .leftMouseDragged : button == .right ? .rightMouseDragged
                    : .otherMouseDragged
            case .mouseMoved:
                button = .left
                type = .mouseMoved
            default:
                return nil
            }
            let cgEvent = CGEvent(
                mouseEventSource: nil,
                mouseType: type,
                mouseCursorPosition: location,
                mouseButton: button
            )
            if case let .other(number)? = Self.liveButton(kind) {
                cgEvent?.setIntegerValueField(.mouseEventButtonNumber, value: Int64(number))
            }
            if type != .mouseMoved {
                cgEvent?.setIntegerValueField(.mouseEventClickState, value: Int64(max(clickCount, 1)))
            }
            return cgEvent
        }

        private func scrollEvent(_ scroll: LiveScroll, at location: CGPoint) -> CGEvent? {
            let cgEvent = CGEvent(
                scrollWheelEvent2Source: nil,
                units: scroll.isPrecise ? .pixel : .line,
                wheelCount: 2,
                wheel1: Int32(scroll.deltaY.rounded()),
                wheel2: Int32(scroll.deltaX.rounded()),
                wheel3: 0
            )
            cgEvent?.location = location
            if scroll.isPrecise {
                cgEvent?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                cgEvent?.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: scroll.deltaY)
                cgEvent?.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: scroll.deltaX)
                cgEvent?.setIntegerValueField(
                    .scrollWheelEventScrollPhase,
                    value: Self.scrollPhase(scroll.phase)
                )
                cgEvent?.setIntegerValueField(
                    .scrollWheelEventMomentumPhase,
                    value: Self.momentumPhase(scroll.momentumPhase)
                )
            }
            return cgEvent
        }

        private static func liveButton(_ kind: LiveInputEvent.Kind) -> LiveMouseButton? {
            switch kind {
            case let .mouseDown(button), let .mouseUp(button), let .mouseDragged(button):
                button
            default:
                nil
            }
        }

        private static func cgButton(_ button: LiveMouseButton) -> CGMouseButton {
            switch button {
            case .left:
                .left
            case .right:
                .right
            case .other:
                .center
            }
        }

        /// `NSEvent.Phase` bits to `CGScrollPhase` values (began 1, changed
        /// 2, ended 4, cancelled 8, may begin 128).
        private static func scrollPhase(_ phase: UInt) -> Int64 {
            let appKit = NSEvent.Phase(rawValue: phase)
            let pairs: [(NSEvent.Phase, Int64)] = [
                (.began, 1), (.changed, 2), (.ended, 4), (.cancelled, 8), (.mayBegin, 128),
            ]
            return pairs.first { appKit.contains($0.0) }?.1 ?? 0
        }

        /// `NSEvent.Phase` bits to `CGMomentumScrollPhase` values (begin 1,
        /// continue 2, end 3).
        private static func momentumPhase(_ phase: UInt) -> Int64 {
            let appKit = NSEvent.Phase(rawValue: phase)
            if appKit.contains(.began) {
                return 1
            }
            if appKit.contains(.changed) {
                return 2
            }
            if appKit.contains(.ended) || appKit.contains(.cancelled) {
                return 3
            }
            return 0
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
