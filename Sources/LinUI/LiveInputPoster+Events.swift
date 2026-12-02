#if os(macOS)
    import AppKit
    import CoreGraphics
    import LinUICore

    extension LiveInputPoster {
        func makeEvent(
            _ event: LiveInputEvent,
            pointerLocation: CGPoint? = nil,
            source: CGEventSource? = nil
        ) -> CGEvent? {
            let flags = CGEventFlags(rawValue: event.flags)
            switch event.kind {
            case let .keyDown(key):
                return keyEvent(key, down: true, flags: flags, source: source)
            case let .keyUp(key):
                return keyEvent(key, down: false, flags: flags, source: source)
            case let .flagsChanged(keyCode):
                let cgEvent = CGEvent(
                    keyboardEventSource: source,
                    virtualKey: CGKeyCode(keyCode),
                    keyDown: true
                )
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
                scrollEvent(scroll, at: location, source: source)
            } else {
                mouseEvent(event.kind, at: location, clickCount: event.clickCount, source: source)
            }
            cgEvent?.flags = flags
            return cgEvent
        }

        private func keyEvent(
            _ key: LiveKey,
            down: Bool,
            flags: CGEventFlags,
            source: CGEventSource?
        ) -> CGEvent? {
            let cgEvent = CGEvent(
                keyboardEventSource: source,
                virtualKey: CGKeyCode(key.keyCode),
                keyDown: down
            )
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
            clickCount: Int,
            source: CGEventSource?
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
                mouseEventSource: source,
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

        private func scrollEvent(
            _ scroll: LiveScroll,
            at location: CGPoint,
            source: CGEventSource?
        ) -> CGEvent? {
            let cgEvent = CGEvent(
                scrollWheelEvent2Source: source,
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
    }
#endif
