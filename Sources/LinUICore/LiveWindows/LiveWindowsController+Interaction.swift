#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation

/// Clicks, scrolls and keys in a picture, sent to the source window.
///
/// A first click on a live picture starts interacting. That needs
/// Accessibility: LinUI checks it without prompting, and when it isn't
/// allowed and LinUI never asked, the tile explains why before anything
/// asks macOS. Without it a click brings the app to the front, as in the
/// view-only panel. Nothing here runs while the switch is off.
public extension LiveWindowsController {
    /// Checks Accessibility again without prompting: when LinUI becomes
    /// active, after System Settings. Leaves `.unknown` alone until an
    /// interaction or a request made it known.
    func checkInputPermission() {
        guard isArmed, let input else {
            return
        }
        if input.accessibilityTrusted() {
            inputPermission = .granted
        } else if inputPermission != .unknown || settings.accessibilityRequested {
            inputPermission = settings.accessibilityRequested ? .denied : .notRequested
        }
    }

    /// A click on a picture that isn't interacted with yet.
    @discardableResult
    func beginInteraction(tileID: String) -> LiveInteractionStart {
        guard isArmed, interactionTarget(for: tileID) != nil else {
            return .viewOnly
        }
        if interactingTileID == tileID {
            return .interacting
        }
        guard let input else {
            bringToFront(tileID: tileID)
            return .viewOnly
        }
        if input.accessibilityTrusted() {
            inputPermission = .granted
            accessibilityPromptTileID = nil
            if let other = interactingTileID {
                endInteraction(tileID: other)
            }
            interactingTileID = tileID
            noteInput()
            return .interacting
        }
        if settings.accessibilityRequested {
            inputPermission = .denied
            bringToFront(tileID: tileID)
            return .viewOnly
        }
        inputPermission = .notRequested
        accessibilityPromptTileID = tileID
        return .needsPermission
    }

    /// The Allow button of the explanation: asks macOS (its prompt shows
    /// once). Usually still off until the user turns LinUI on in System
    /// Settings; becoming active checks again.
    func requestAccessibility() {
        guard isArmed, let input else {
            return
        }
        settings.accessibilityRequested = true
        inputPermission = input.requestAccessibility() ? .granted : .denied
        accessibilityPromptTileID = nil
    }

    /// Shows the explanation again (the view-only footer's button).
    func showAccessibilityPrompt(tileID: String) {
        guard isArmed, input != nil else {
            return
        }
        accessibilityPromptTileID = tileID
    }

    /// Not Now: the picture stays view-only, clicks bring the app forward.
    func dismissAccessibilityPrompt() {
        guard accessibilityPromptTileID != nil else {
            return
        }
        accessibilityPromptTileID = nil
        settings.accessibilityRequested = true
        if inputPermission != .granted {
            inputPermission = .denied
        }
    }

    /// Esc, a click elsewhere, or the picture went away: keys stay in LinUI
    /// again and the frame rate drops back.
    func endInteraction(tileID: String) {
        guard interactingTileID == tileID else {
            return
        }
        let target = interactionTarget(for: tileID)
        interactingTileID = nil
        LiveInputTrace.shared.clearUndelivered(tileID: tileID)
        idleTask?.cancel()
        idleTask = nil
        isInputBoosted = false
        if let target {
            input?.endDelivery(to: target)
        }
        update()
    }

    func setInputDelivery(_ delivery: LiveInputDelivery) {
        inputDelivery = delivery
        settings.inputDelivery = delivery
    }

    /// Sends an event from the picture of the tile being interacted with.
    /// Mouse events need `viewPoint` and `geometry`: a click or scroll in the
    /// letterbox, outside the window, is dropped; a drag or release past the
    /// edge is kept on it. Scroll deltas are divided by the zoom, so the
    /// content follows the fingers. Returns whether it was sent.
    @discardableResult
    func send(
        _ kind: LiveInputEvent.Kind,
        at viewPoint: CGPoint? = nil,
        in geometry: LiveStreamGeometry? = nil,
        clickCount: Int = 0,
        flags: UInt64 = 0,
        tileID: String
    ) -> Bool {
        let tile = tiles.first { $0.id == tileID }
        let context = LiveInputTrace.Context(
            tileID: tileID,
            app: tile?.app.title ?? "—",
            windowID: tile?.window?.id
        )
        var event = LiveInputEvent(kind: kind, clickCount: clickCount, flags: flags)
        if let reason = inputRejection(tileID: tileID) {
            return traceDropped(event, context: context, reason: reason)
        }
        guard let input, let target = interactionTarget(for: tileID) else {
            return traceDropped(event, context: context, reason: "target-unavailable")
        }
        if event.isMouse {
            guard let viewPoint, let geometry else {
                return traceDropped(event, context: context, reason: "missing-geometry")
            }
            guard let mapped = Self.windowPoint(for: kind, at: viewPoint, in: geometry) else {
                return traceDropped(event, context: context, reason: "letterbox")
            }
            event.windowPoint = mapped
            event.isClamped = geometry.windowPoint(at: viewPoint) == nil
            if case var .scroll(scroll) = kind, scroll.isPrecise {
                scroll.deltaX /= geometry.scale
                scroll.deltaY /= geometry.scale
                event.kind = .scroll(scroll)
            }
            input.postPointer(event, to: target, context: context)
        } else {
            input.post(event, to: target)
        }
        noteInput()
        return true
    }

    private func inputRejection(tileID: String) -> String? {
        if !isArmed {
            return "live-windows-off"
        }
        if interactingTileID != tileID {
            return "tile-not-interacting"
        }
        if inputPermission != .granted {
            return "accessibility-not-granted"
        }
        if input == nil {
            return "input-backend-unavailable"
        }
        return nil
    }

    private func traceDropped(
        _ event: LiveInputEvent,
        context: LiveInputTrace.Context,
        reason: String
    ) -> Bool {
        if event.isMouse {
            let state = input?.diagnosticState() ?? "unavailable"
            LiveInputTrace.shared.record(
                event,
                context: context,
                result: .skipped(reason),
                before: state,
                after: state
            )
        }
        return false
    }

    /// Ends interaction with a tile that stopped being live.
    internal func endInteractionIfGone() {
        guard let tileID = interactingTileID else {
            return
        }
        let live = tiles.first { $0.id == tileID }?.status == .live
        if !live || !capturesTile(tileID) {
            endInteraction(tileID: tileID)
        }
    }

    internal func releaseInteraction() {
        if let tileID = interactingTileID {
            endInteraction(tileID: tileID)
        }
    }

    private static func windowPoint(
        for kind: LiveInputEvent.Kind,
        at viewPoint: CGPoint,
        in geometry: LiveStreamGeometry
    ) -> CGPoint? {
        switch kind {
        case .mouseDragged, .mouseUp:
            geometry.clampedWindowPoint(at: viewPoint)
        default:
            geometry.windowPoint(at: viewPoint)
        }
    }

    /// The live window of the tile, where events go.
    private func interactionTarget(for tileID: String) -> LiveInputTarget? {
        guard let tile = tiles.first(where: { $0.id == tileID }), tile.status == .live,
              let app = tile.runningApp, let window = tile.window
        else {
            return nil
        }
        return LiveInputTarget(
            pid: app.pid,
            windowID: window.id,
            frame: CGRect(x: window.originX, y: window.originY, width: window.width, height: window.height),
            delivery: inputDelivery
        )
    }

    /// Input arrived: the interacting tile streams at the higher frame rate
    /// until `idleDelay` passes without any.
    private func noteInput() {
        lastInput = .now
        if !isInputBoosted {
            isInputBoosted = true
            update()
        }
        guard idleTask == nil else {
            return
        }
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let deadline = self.map({ $0.lastInput + $0.idleDelay }) else {
                    return
                }
                if ContinuousClock.now >= deadline {
                    self?.inputWentIdle()
                    return
                }
                try? await Task.sleep(until: deadline, clock: .continuous)
            }
        }
    }

    private func inputWentIdle() {
        idleTask = nil
        guard isInputBoosted else {
            return
        }
        isInputBoosted = false
        update()
    }
}
