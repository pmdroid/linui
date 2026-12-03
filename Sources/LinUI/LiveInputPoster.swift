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
        var chromiumAXRequests: [pid_t: Date] = [:]
        private var axGesture = LiveAXGesture<AXUIElement>(sameElement: { CFEqual($0, $1) })
        private var gestureWindow: UInt32?
        private var gesturePID: pid_t?
        private let skyLight = LiveInputSkyLight()
        private var focusedWindow: UInt32?
        private var primedWindow: UInt32?
        private var scrollKeys = LiveScrollKeys()

        struct FocusReturn {
            let sourcePID: pid_t
            let deadline: ContinuousClock.Instant
        }

        static var focusReturn: FocusReturn?
        static let pointerEventTag: Int64 = 0x4C49_4E55_494C_4956

        static func isForwardedPointer(_ event: NSEvent) -> Bool {
            event.cgEvent?.getIntegerValueField(.eventSourceUserData) == pointerEventTag
        }

        static var isReturningFocus: Bool {
            guard let focusReturn, ContinuousClock.now < focusReturn.deadline else {
                return false
            }
            return true
        }

        static func restoreFocus() {
            if let focusReturn, !NSApp.isActive,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == focusReturn.sourcePID
            {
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
            if focusedWindow != target.windowID {
                prepareWindow(target)
            }
            makeEvent(event)?.postToPid(target.pid)
        }

        func postPointer(
            _ event: LiveInputEvent,
            to target: LiveInputTarget,
            context: LiveInputTrace.Context
        ) {
            let before = diagnosticState()
            let preferred = UserDefaults.standard.string(forKey: LiveInputTier.defaultsKey)
                .flatMap(LiveInputTier.init(rawValue:)) ?? .auto
            let enabled = UserDefaults.standard.bool(forKey: LiveCDPInput.enabledKey)
            let endpoint = enabled ? LiveCDPPointer.endpoint(for: target.pid) : nil
            let cdpRejection = LiveCDPInput.rejection(enabled: enabled, hasEndpoint: endpoint != nil)
            let selection: LiveInputTier = preferred == .auto && cdpRejection == nil ? .cdp : preferred
            if gestureWindow != target.windowID || gesturePID != target.pid {
                axGesture.reset()
                gestureWindow = target.windowID
                gesturePID = target.pid
            }

            var globalPoint: CGPoint?
            let decision = axGesture.route(event, selection: selection, match: {
                self.accessibilityMatch(event, target: target, globalPoint: &globalPoint)
            }, press: { element in
                let result = AXUIElementPerformAction(element, "AXPress" as CFString)
                return result == .success ? .ok : .failed("ax-press-\(result.rawValue)")
            }, pointer: { input, route in
                if input == event {
                    return self.routePointer(
                        input, to: target, selection: route, context: context,
                        endpoint: endpoint, cdpRejection: cdpRejection, globalPoint: &globalPoint
                    )
                }
                var replayPoint: CGPoint?
                let replay = self.routePointer(
                    input, to: target, selection: route, context: context,
                    endpoint: endpoint, cdpRejection: cdpRejection, globalPoint: &replayPoint
                )
                LiveInputTrace.shared.record(
                    input, context: context, globalPoint: replayPoint, tier: replay.tier,
                    result: replay.result, skips: replay.skips, before: before, after: self.diagnosticState()
                )
                return replay
            })
            // The CDP queue records the result after the browser replies.
            if decision.tier == .cdp, decision.result == .ok {
                return
            }
            var skips = decision.skips
            if preferred == .auto, let cdpRejection {
                let reason = "cdp:\(cdpRejection)"
                if !skips.contains(reason) {
                    skips.insert(reason, at: 0)
                }
            }
            LiveInputTrace.shared.record(
                event, context: context, globalPoint: globalPoint, tier: decision.tier,
                result: decision.result, skips: skips, before: before, after: diagnosticState()
            )
        }

        private func routePointer(
            _ event: LiveInputEvent,
            to target: LiveInputTarget,
            selection: LiveInputTier,
            context: LiveInputTrace.Context,
            endpoint: LiveCDPPointer.Endpoint?,
            cdpRejection: String?,
            globalPoint: inout CGPoint?
        ) -> LiveInputRouter.Decision {
            if selection == .cdp {
                return LiveInputRouter.route(selection, through: [
                    .init(id: .cdp, canHandle: { cdpRejection }, post: {
                        guard let endpoint else { return .skipped("cdp-unsupported-app") }
                        self.cdp.enqueue(
                            event, to: target, context: context, endpoint: endpoint,
                            diagnosticState: self.diagnosticState
                        )
                        return .ok
                    }),
                ])
            }
            if case .mouseDown = event.kind {
                hidPress = nil
            }
            if case .mouseDragged = event.kind {
                hidPress = nil
            }
            let tuning = LiveInputTuning.current()
            let location = event.windowPoint.map {
                pointerLocation($0, target: target, allowCovered: true, tuning: tuning)
            }
            let point = location?.point
            let rejection = location?.reason ?? "missing-window-point"
            let geometryReason = rejection.isEmpty ? nil : rejection
            let chromium = NSRunningApplication(processIdentifier: target.pid).map(Self.isChromium) ?? false
            globalPoint = point ?? globalPoint
            return LiveInputRouter.route(selection, through: [
                .init(id: .skylight, canHandle: {
                    self.skyLightRejection(target, geometryReason: geometryReason, tuning: tuning)
                }, post: {
                    self.postRouted(
                        event, to: target, at: point, privately: true, chromium: chromium, tuning: tuning
                    )
                }),
                .init(id: .pid, canHandle: {
                    chromium && !tuning
                        .isOn(.chromiumWindowPID) ? "chromium-pointer-unsupported" : geometryReason
                }, post: {
                    self.postRouted(
                        event, to: target, at: point, privately: false, chromium: false, tuning: tuning
                    )
                }),
                .init(id: .scrollKeys, canHandle: {
                    event.isScroll ? nil : "scroll-only"
                }, post: {
                    self.postScrollKeys(event, to: target)
                }),
                .init(id: .hid, canHandle: {
                    guard target.delivery == .allowBriefFocusSwitch else { return "focus-switch-disabled" }
                    return geometryReason
                }, post: {
                    self.scheduleHIDClick(event, to: target, context: context, before: self.diagnosticState())
                }),
            ])
        }

        /// Why the SkyLight tier can't take the event, after sending the
        /// focus-without-raise record once per window. With the
        /// `skyLightWithoutFocus` tuning a failed record no longer skips it.
        private func skyLightRejection(
            _ target: LiveInputTarget, geometryReason: String?, tuning: LiveInputTuning
        ) -> String? {
            guard skyLight.available else { return "private-api-unavailable" }
            if let geometryReason {
                return geometryReason
            }
            if focusedWindow != target.windowID {
                guard skyLight.focus(target) || tuning.isOn(.skyLightWithoutFocus) else {
                    return "focus-without-raise-failed"
                }
                focusedWindow = target.windowID
                primedWindow = nil
                // The target handles the focus record on its own event loop.
                Thread.sleep(forTimeInterval: 0.05)
            }
            return nil
        }

        static func isChromium(_ app: NSRunningApplication) -> Bool {
            let identifier = app.bundleIdentifier?.lowercased() ?? ""
            if identifier == "com.google.chrome" || identifier.hasPrefix("com.google.chrome.")
                || identifier == "org.chromium.chromium"
                || LiveAppMatcher.normalizedName(app.localizedName ?? "") == "grokbot"
            {
                return true
            }
            guard let bundle = app.bundleURL else { return false }
            let frameworks = bundle.appendingPathComponent("Contents/Frameworks")
            return [
                "Electron Framework",
                "Chromium Framework",
                "Google Chrome Framework",
                "Microsoft Edge Framework",
                "Brave Browser Framework",
            ].contains {
                FileManager.default
                    .fileExists(atPath: frameworks.appendingPathComponent("\($0).framework").path)
            }
        }

        private func postRouted(
            _ input: LiveInputEvent, to target: LiveInputTarget, at global: CGPoint?,
            privately: Bool, chromium: Bool, tuning: LiveInputTuning
        ) -> LiveInputResult {
            let source = tuning.isOn(.hidSystemSource) ? CGEventSource(stateID: .hidSystemState) : nil
            guard let global, let local = input.windowPoint,
                  let event = makeEvent(input, pointerLocation: global, source: source)
            else {
                return .failed("event-creation")
            }
            if !privately {
                prepareWindow(target)
            }
            if chromium, case .mouseDown = input.kind, primedWindow != target.windowID {
                let outside = CGPoint(x: -1, y: -1)
                let outsideGlobal = CGPoint(x: global.x - local.x - 1, y: global.y - local.y - 1)
                if let hover = makeEvent(.init(kind: .mouseMoved), pointerLocation: global, source: source),
                   let down = makeEvent(
                       .init(kind: .mouseDown(.left)), pointerLocation: outsideGlobal, source: source
                   ),
                   let up = makeEvent(
                       .init(kind: .mouseUp(.left)),
                       pointerLocation: outsideGlobal,
                       source: source
                   )
                {
                    skyLight.post(hover, to: target, localPoint: local, privately: true)
                    skyLight.post(down, to: target, localPoint: outside, privately: true)
                    skyLight.post(up, to: target, localPoint: outside, privately: true)
                    primedWindow = target.windowID
                }
            }
            skyLight.post(event, to: target, localPoint: local, privately: privately)
            return .ok
        }

        private func postScrollKeys(_ input: LiveInputEvent, to target: LiveInputTarget) -> LiveInputResult {
            guard case let .scroll(scroll) = input.kind else { return .skipped("scroll-only") }
            let codes = scrollKeys.consume(scroll, windowID: target.windowID)
            for code in codes {
                let key = LiveKey(keyCode: code)
                post(.init(kind: .keyDown(key)), to: target)
                post(.init(kind: .keyUp(key)), to: target)
            }
            return codes.isEmpty ? .skipped("scroll-delta-accumulated") : .ok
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
            if gestureWindow == target.windowID, gesturePID == target.pid {
                axGesture.reset()
                gestureWindow = nil
                gesturePID = nil
            }
            if focusedWindow == target.windowID {
                focusedWindow = nil
            }
            if primedWindow == target.windowID {
                primedWindow = nil
            }
            scrollKeys = LiveScrollKeys()
            if hidPress?.windowID == target.windowID {
                hidPress = nil
            }
            hidClick?.cancel()
        }

        var hidClick: Task<Void, Never>?
        var hidPress: (windowID: UInt32, button: LiveMouseButton)?

        func pointerLocation(
            _ windowPoint: CGPoint,
            target: LiveInputTarget,
            allowCovered: Bool = false,
            tuning: LiveInputTuning = .current()
        ) -> (point: CGPoint?, reason: String) {
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
            ) as? [[String: Any]] ?? []
            let source = windows.first { $0["kCGWindowNumber"] as? UInt32 == target.windowID }
            let onScreen = source.flatMap { $0["kCGWindowOwnerPID"] as? pid_t == target.pid ? $0 : nil }
            let listed = tuning.isOn(.listedBounds) && onScreen == nil
                ? Self.currentWindow(target.windowID).flatMap {
                    $0["kCGWindowOwnerPID"] as? pid_t == target.pid ? Self.windowBounds($0) : nil
                }
                : nil
            let mainDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
            let displays = NSScreen.screens.map {
                LiveStreamGeometry.flipped($0.frame, mainDisplayHeight: mainDisplayHeight)
            }
            let placement = LiveStreamGeometry.pointerPlacement(
                windowPoint,
                onScreenWindowBounds: onScreen.flatMap(Self.windowBounds),
                listedWindowBounds: listed,
                displayBounds: displays,
                allowListedBounds: tuning.isOn(.listedBounds)
            )
            guard let location = placement.point else {
                return (nil, placement.reason)
            }
            if allowCovered || placement.usedListedBounds {
                return (location, "")
            }
            let hit = windows.first { window in
                Self.windowBounds(window)?.contains(location) == true
            }
            return (location, hit?["kCGWindowNumber"] as? UInt32 == target.windowID ? "" : "target-covered")
        }

        static func windowBounds(_ window: [String: Any]) -> CGRect? {
            guard let bounds = window["kCGWindowBounds"] as? NSDictionary else {
                return nil
            }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }

        /// The window's top-left corner right now, in case it moved since
        /// the last listing.
        static func currentWindow(_ windowID: UInt32) -> [String: Any]? {
            let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]]
            return list?.first { $0["kCGWindowNumber"] as? UInt32 == windowID }
        }
    }

    // MARK: Accessibility

    extension LiveInputPoster {
        private func setMain(_ window: AXUIElement) {
            _ = AXUIElementSetAttributeValue(window, "AXMain" as CFString, NSNumber(value: true))
        }

        /// The app's Accessibility window at the target's frame. Accessibility
        /// positions use the same top-left global space as CoreGraphics.
        func axWindow(for target: LiveInputTarget) -> AXUIElement? {
            let app = AXUIElementCreateApplication(target.pid)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &value) == .success,
                  let windows = value as? [AXUIElement]
            else {
                return nil
            }
            let frame = Self.currentWindow(target.windowID).flatMap(Self.windowBounds) ?? target.frame
            return windows.first { window in
                Self.axFrame(window).map { Self.matchesWindowFrame($0, frame) } ?? false
            }
        }

        static func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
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

        static func size(_ element: AXUIElement, _ attribute: String) -> CGSize? {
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
