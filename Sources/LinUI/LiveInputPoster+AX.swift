#if os(macOS)
    import AppKit
    import ApplicationServices
    import LinUICore

    extension LiveInputPoster {
        func accessibilityMatch(
            _ event: LiveInputEvent,
            target: LiveInputTarget,
            globalPoint: inout CGPoint?
        ) -> LiveAXGesture<AXUIElement>.Match {
            guard AXIsProcessTrusted() else {
                return .skipped("accessibility-not-granted")
            }
            guard let source = Self.currentWindow(target.windowID),
                  source["kCGWindowOwnerPID"] as? pid_t == target.pid,
                  let frame = Self.windowBounds(source)
            else {
                return .skipped("ax-target-window-unavailable")
            }
            guard let local = event.windowPoint,
                  CGRect(origin: .zero, size: frame.size).contains(local)
            else {
                return .skipped("ax-point-outside-window")
            }
            let point = CGPoint(x: frame.minX + local.x, y: frame.minY + local.y)
            globalPoint = point
            let app = AXUIElementCreateApplication(target.pid)
            if case .mouseDown = event.kind, let reason = requestChromiumAccessibility(app, pid: target.pid) {
                return .skipped(reason)
            }
            return Self.pressableElement(in: app, frame: frame, point: point, pid: target.pid)
        }

        private static func pressableElement(
            in app: AXUIElement,
            frame: CGRect,
            point: CGPoint,
            pid: pid_t
        ) -> LiveAXGesture<AXUIElement>.Match {
            guard let windows = attribute(app, "AXWindows") as? [AXUIElement] else {
                return .skipped("ax-window-list-unavailable")
            }
            let matches = windows.filter { window in
                guard let bounds = axFrame(window) else { return false }
                return matchesWindowFrame(bounds, frame)
            }
            guard matches.count == 1, let window = matches.first else {
                return .skipped(matches.isEmpty ? "ax-window-no-match" : "ax-window-ambiguous")
            }
            var hit: AXUIElement?
            let result = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
            guard result == .success, let hit else {
                return .skipped("ax-hit-test-\(result.rawValue)")
            }
            guard belongsToWindow(hit, window: window, pid: pid) else {
                return .skipped("ax-hit-window-mismatch")
            }
            var candidate = hit
            for _ in 0 ..< 6 {
                if CFEqual(candidate, window) {
                    break
                }
                if canPress(candidate, at: point) {
                    return .element(candidate)
                }
                guard let parent = axElementAttribute(candidate, "AXParent"),
                      belongsToWindow(parent, window: window, pid: pid)
                else {
                    break
                }
                candidate = parent
            }
            return .skipped("ax-no-pressable-element")
        }

        private static func belongsToWindow(_ element: AXUIElement, window: AXUIElement, pid: pid_t) -> Bool {
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == pid else {
                return false
            }
            var ancestor = element
            for _ in 0 ..< 32 {
                if CFEqual(ancestor, window) {
                    return true
                }
                if let reported = axElementAttribute(ancestor, "AXWindow") {
                    return CFEqual(reported, window)
                }
                guard let parent = axElementAttribute(ancestor, "AXParent") else { return false }
                ancestor = parent
            }
            return false
        }

        private static func canPress(_ element: AXUIElement, at point: CGPoint) -> Bool {
            let roles = ["AXLink", "AXButton", "AXCheckBox", "AXMenuItem", "AXTab", "AXRadioButton"]
            guard let role = attribute(element, "AXRole") as? String, roles.contains(role),
                  axFrame(element)?.contains(point) == true,
                  (attribute(element, "AXEnabled") as? Bool) != false
            else {
                return false
            }
            var actions: CFArray?
            return AXUIElementCopyActionNames(element, &actions) == .success
                && (actions as? [String])?.contains("AXPress") == true
        }

        static func matchesWindowFrame(_ bounds: CGRect, _ frame: CGRect) -> Bool {
            abs(bounds.minX - frame.minX) < 2 && abs(bounds.minY - frame.minY) < 2
                && abs(bounds.width - frame.width) < 2 && abs(bounds.height - frame.height) < 2
        }

        static func axFrame(_ element: AXUIElement) -> CGRect? {
            guard let origin = point(element, "AXPosition"), let size = size(element, "AXSize") else {
                return nil
            }
            return CGRect(origin: origin, size: size)
        }

        private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }

        private static func axElementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
            guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else {
                return nil
            }
            // swiftlint:disable:next force_cast
            return value as! AXUIElement
        }

        private func requestChromiumAccessibility(_ element: AXUIElement, pid: pid_t) -> String? {
            guard let process = NSRunningApplication(processIdentifier: pid), Self.isChromium(process) else {
                return nil
            }
            let launch = process.launchDate ?? .distantPast
            if chromiumAXRequests[pid] == launch {
                return nil
            }
            let manual = AXUIElementSetAttributeValue(
                element,
                "AXManualAccessibility" as CFString,
                kCFBooleanTrue
            )
            if manual != .success {
                let enhanced = "AXEnhancedUserInterface"
                let result = AXUIElementSetAttributeValue(element, enhanced as CFString, kCFBooleanTrue)
                // Chromium can forward the write to AppKit after scheduling renderer activation.
                guard result == .success || result == .notImplemented
                    || (Self.attribute(element, enhanced) as? Bool) == true
                else {
                    return "ax-chromium-setup-\(manual.rawValue)-\(result.rawValue)"
                }
            }
            // Repeated enable requests can restart Chromium's debounce.
            chromiumAXRequests[pid] = launch
            return nil
        }

        private static func isChromium(_ app: NSRunningApplication) -> Bool {
            let identifier = app.bundleIdentifier?.lowercased() ?? ""
            let name = LiveAppMatcher.normalizedName(app.localizedName ?? "")
            return identifier == "com.google.chrome" || identifier.hasPrefix("com.google.chrome.")
                || identifier == "org.chromium.chromium" || name == "grokbot"
                || app.bundleURL.map {
                    FileManager.default
                        .fileExists(atPath: $0
                            .appending(path: "Contents/Frameworks/Electron Framework.framework").path)
                } == true
        }
    }
#endif
