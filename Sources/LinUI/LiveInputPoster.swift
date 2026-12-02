#if os(macOS)
    import AppKit
    import ApplicationServices
    import CoreGraphics
    import LinUICore

    /// Sends clicks, scrolls and keys from a live picture to the source
    /// window with `CGEvent`s posted to its process (`CGEventPostToPid`), so
    /// LinUI stays in front and keeps focus. Needs Accessibility; the
    /// controller asks for it only when the user first interacts.
    ///
    /// Coordinates: `CGEvent` locations, `SCWindow.frame` and
    /// `CGWindowListCopyWindowInfo` bounds all use the CoreGraphics global
    /// space (origin at the top left of the main display, y down), so a
    /// window point plus the window's current origin is the event's
    /// location. AppKit's bottom-left space isn't involved.
    @MainActor
    final class LiveInputPoster: LiveInputBackend {
        /// Windows already made their app's main window for this interaction.
        private var preparedWindows: Set<UInt32> = []
        /// The raise fallback gives focus back to LinUI once input pauses.
        private var restoreTask: Task<Void, Never>?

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
            if target.delivery == .raiseWindow {
                raise(target, for: event)
            }
            guard let cgEvent = makeEvent(event, for: target) else {
                return
            }
            cgEvent.postToPid(target.pid)
        }

        func endDelivery(to target: LiveInputTarget) {
            preparedWindows.remove(target.windowID)
            if target.delivery == .raiseWindow {
                restoreFocus(after: .zero)
            }
        }

        // MARK: Events

        private func makeEvent(_ event: LiveInputEvent, for target: LiveInputTarget) -> CGEvent? {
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
            guard let windowPoint = event.windowPoint else {
                return nil
            }
            let origin = currentOrigin(of: target.windowID) ?? target.frame.origin
            let location = LiveStreamGeometry.screenPoint(windowPoint, windowOrigin: origin)
            let cgEvent: CGEvent? = if case let .scroll(scroll) = event.kind {
                scrollEvent(scroll, at: location)
            } else {
                mouseEvent(event.kind, at: location, clickCount: event.clickCount)
            }
            cgEvent?.flags = flags
            // Tells AppKit in the target which of its windows is under the
            // pointer: LinUI is in front of it at that spot.
            cgEvent?.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(target.windowID))
            cgEvent?.setIntegerValueField(
                .mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
                value: Int64(target.windowID)
            )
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
                let bounds = list.first?["kCGWindowBounds"] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else {
                return nil
            }
            return rect.origin
        }

        // MARK: Raise fallback

        /// For apps that ignore events in the background: raises the window
        /// and activates its app before a press or key, and gives focus back
        /// to LinUI once input pauses.
        private func raise(_ target: LiveInputTarget, for event: LiveInputEvent) {
            switch event.kind {
            case .mouseDown, .keyDown:
                break
            default:
                restoreFocus(after: .milliseconds(600))
                return
            }
            if let window = axWindow(for: target) {
                _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
                setMain(window)
            }
            if let app = NSRunningApplication(processIdentifier: target.pid), !app.isActive {
                NSApp.yieldActivation(to: app)
                _ = app.activate(from: .current, options: [])
            }
            restoreFocus(after: .milliseconds(600))
        }

        private func restoreFocus(after delay: Duration) {
            restoreTask?.cancel()
            restoreTask = Task { @MainActor in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else {
                    return
                }
                NSApp.activate()
            }
        }

        // MARK: Accessibility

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
