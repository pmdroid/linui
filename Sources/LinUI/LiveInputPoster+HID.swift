#if os(macOS)
    import AppKit
    import ApplicationServices
    import CoreGraphics
    import LinUICore

    extension LiveInputPoster {
        func scheduleHIDClick(
            _ input: LiveInputEvent, to target: LiveInputTarget,
            context: LiveInputTrace.Context, before: String
        ) -> LiveInputResult {
            switch input.kind {
            case let .mouseDown(button):
                hidPress = (target.windowID, button)
                return .queued
            case .mouseDragged:
                hidPress = nil
                return .skipped("hid-drag-unsupported")
            case .mouseUp:
                break
            default:
                return .skipped("hid-click-only")
            }
            defer { hidPress = nil }
            guard hidClick == nil else { return .skipped("hid-click-in-progress") }
            guard let local = input.windowPoint, case let .mouseUp(button) = input.kind,
                  hidPress?.windowID == target.windowID, hidPress?.button == button,
                  let app = NSRunningApplication(processIdentifier: target.pid),
                  let window = axWindow(for: target), NSApp.isActive
            else {
                return .skipped("hid-activation-unavailable")
            }
            Self.focusReturn = FocusReturn(sourcePID: target.pid, deadline: .now + .milliseconds(250))
            NSApp.yieldActivation(to: app)
            guard app.activate(from: .current, options: []) else {
                Self.focusReturn = nil
                return .failed("hid-activation")
            }
            hidClick = Task { @MainActor in
                var point: CGPoint?
                var result = LiveInputResult.failed("hid-activation-timeout")
                let deadline = ContinuousClock.now + .milliseconds(130)
                defer {
                    Self.focusReturn = nil
                    self.hidClick = nil
                    LiveInputTrace.shared.record(
                        input, context: context, globalPoint: point, tier: .hid, result: result,
                        before: before, after: self.diagnosticState()
                    )
                }
                while !app.isActive, ContinuousClock.now < deadline, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                if app.isActive, !Task.isCancelled {
                    _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
                    let check = self.pointerLocation(local, target: target)
                    point = check.point
                    if let point, check.reason.isEmpty {
                        result = await self.deliverHIDClick(input, button: button, at: point)
                    } else {
                        result = .skipped(check.reason)
                    }
                }
                result = await self.restoreHIDFocus(from: app, result: result)
            }
            return .queued
        }

        private func restoreHIDFocus(
            from app: NSRunningApplication, result: LiveInputResult
        ) async -> LiveInputResult {
            Self.restoreFocus()
            let deadline = Self.focusReturn?.deadline ?? .now
            while app.isActive, ContinuousClock.now < deadline, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
            }
            return result == .ok && !NSApp.isActive ? .failed("focus-restore") : result
        }

        private func deliverHIDClick(
            _ input: LiveInputEvent, button: LiveMouseButton, at point: CGPoint
        ) async -> LiveInputResult {
            var press = input
            press.kind = .mouseDown(button)
            guard let down = makeEvent(press, pointerLocation: point),
                  let up = makeEvent(input, pointerLocation: point),
                  let cursor = CGEvent(source: nil)?.location
            else {
                return .failed("event-creation")
            }
            guard CGAssociateMouseAndMouseCursorPosition(0) == .success else {
                return .failed("cursor-disconnect")
            }
            let result: LiveInputResult
            if CGWarpMouseCursorPosition(point) == .success {
                for event in [down, up] {
                    event.setIntegerValueField(.eventSourceUserData, value: Self.pointerEventTag)
                    event.post(tap: .cghidEventTap)
                }
                // Give WindowServer time to hit-test both events before restoring the cursor.
                try? await Task.sleep(for: .milliseconds(45))
                result = CGWarpMouseCursorPosition(cursor) == .success ? .ok : .failed("cursor-restore")
            } else {
                result = .failed("cursor-warp")
            }
            return CGAssociateMouseAndMouseCursorPosition(1) == .success ? result :
                .failed("cursor-reconnect")
        }
    }
#endif
