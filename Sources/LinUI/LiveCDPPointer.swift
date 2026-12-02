#if os(macOS)
    import AppKit
    import ApplicationServices
    import LinUICore

    @MainActor
    enum LiveCDPPointer {
        private typealias Failure = LiveCDPConnection.Failure

        struct Endpoint {
            let port: Int
            let allowsSingleWindow: Bool
        }

        static func endpoint(for pid: pid_t) -> Endpoint? {
            guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
            if app.bundleIdentifier == WatchedApp.chrome.bundleID {
                return Endpoint(port: LiveCDPInput.chromePort, allowsSingleWindow: false)
            }
            guard let bundle = app.bundleURL, FileManager.default.fileExists(
                atPath: bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path
            ) else { return nil }
            return Endpoint(port: LiveCDPInput.electronPort, allowsSingleWindow: true)
        }

        struct Page {
            let id: String
            let session: String
            let size: CGSize
        }

        static func dispatch(
            _ event: LiveInputEvent,
            to target: LiveInputTarget,
            endpoint: Endpoint,
            pinnedPage: String?,
            stillInteracting: () -> Bool
        ) async throws -> String {
            guard let windowPoint = event.windowPoint,
                  let windows = windowFrames(pid: target.pid),
                  let frame = windows[target.windowID],
                  windows.values.filter({ LiveCDPInput.matches($0, frame) }).count == 1
            else { throw Failure.ambiguousWindow }

            let connection = try await LiveCDPConnection.connect(port: endpoint.port)
            defer { connection.close() }
            let process = try await connection.command("SystemInfo.getProcessInfo")
            let entries = process["processInfo"] as? [[String: Any]] ?? []
            guard entries.contains(where: {
                ($0["type"] as? String)?.lowercased() == "browser" && $0["id"] as? Int32 == target.pid
            }) else { throw Failure.wrongProcess }

            let page = try await visiblePage(
                on: connection, frame: frame, singleWindow: endpoint.allowsSingleWindow && windows.count == 1
            )
            guard pinnedPage == nil || pinnedPage == page.id else { throw Failure.ambiguousPage }
            guard windowFrames(pid: target.pid) == windows,
                  let area = webArea(pid: target.pid, frame: frame)
            else { throw Failure.viewportUnavailable }
            var globalPoint = CGPoint(x: frame.minX + windowPoint.x, y: frame.minY + windowPoint.y)
            switch event.kind {
            case .mouseDragged, .mouseUp:
                globalPoint.x = min(max(globalPoint.x, area.minX), area.maxX.nextDown)
                globalPoint.y = min(max(globalPoint.y, area.minY), area.maxY.nextDown)
            default:
                break
            }
            guard area.contains(globalPoint) else { throw Failure.outsideViewport }
            guard let point = LiveCDPInput.viewportPoint(globalPoint, in: area, cssSize: page.size) else {
                throw Failure.viewportUnavailable
            }
            guard let params = LiveCDPInput.mouseParameters(
                event,
                at: point,
                scale: page.size.height / area.height
            ) else {
                throw Failure.unsupportedPointer
            }
            guard stillInteracting() else { throw Failure.interactionEnded }
            _ = try await connection.command(
                "Input.dispatchMouseEvent",
                params: params,
                pageSession: page.session
            )
            return page.id
        }

        private static func visiblePage(
            on connection: LiveCDPConnection,
            frame: CGRect,
            singleWindow: Bool
        ) async throws -> Page {
            let result = try await connection.command("Target.getTargets")
            let targets = result["targetInfos"] as? [[String: Any]] ?? []
            let ids = targets.filter { $0["type"] as? String == "page" }
                .compactMap { $0["targetId"] as? String }
            var matches: [Page] = []
            for id in ids {
                let match: Bool
                do {
                    let result = try await connection.command(
                        "Browser.getWindowForTarget",
                        params: ["targetId": id]
                    )
                    let bounds = result["bounds"] as? [String: Int] ?? [:]
                    match = Self.matches(bounds, frame: frame)
                } catch Failure.rejected where singleWindow && ids.count == 1 {
                    match = true
                }
                guard match else { continue }
                if let page = try await attach(id, on: connection) {
                    matches.append(page)
                    guard matches.count == 1 else { throw Failure.ambiguousPage }
                }
            }
            guard let page = matches.first else { throw Failure.ambiguousPage }
            return page
        }

        private static func matches(_ bounds: [String: Int], frame: CGRect) -> Bool {
            guard let left = bounds["left"], let top = bounds["top"],
                  let width = bounds["width"], let height = bounds["height"]
            else { return false }
            return LiveCDPInput.matches(CGRect(x: left, y: top, width: width, height: height), frame)
        }

        private static func attach(_ id: String, on connection: LiveCDPConnection) async throws -> Page? {
            let attached = try await connection.command(
                "Target.attachToTarget", params: ["targetId": id, "flatten": true]
            )
            guard let session = attached["sessionId"] as? String else { throw Failure.invalidResponse }
            let tree = try await connection.command("Page.getFrameTree", pageSession: session)
            let root = tree["frameTree"] as? [String: Any]
            let frame = root?["frame"] as? [String: Any]
            guard let frameID = frame?["id"] as? String else { throw Failure.invalidResponse }
            let world = try await connection.command(
                "Page.createIsolatedWorld", params: ["frameId": frameID, "worldName": "LinUI"],
                pageSession: session
            )
            guard let context = world["executionContextId"] as? Int else { throw Failure.invalidResponse }
            let visibility = try await connection.command(
                "Runtime.evaluate",
                params: [
                    "expression": "document.visibilityState",
                    "contextId": context,
                    "returnByValue": true,
                ],
                pageSession: session
            )
            let value = visibility["result"] as? [String: Any]
            guard let state = value?["value"] as? String else { throw Failure.invalidResponse }
            guard state == "visible" else { return nil }
            let metrics = try await connection.command("Page.getLayoutMetrics", pageSession: session)
            let viewport = metrics["cssVisualViewport"] as? [String: Double]
            guard let width = viewport?["clientWidth"], let height = viewport?["clientHeight"],
                  viewport?["scale"] == 1, width > 0, height > 0
            else { throw Failure.viewportUnavailable }
            return Page(id: id, session: session, size: CGSize(width: width, height: height))
        }

        private static func windowFrames(pid: pid_t) -> [UInt32: CGRect]? {
            guard let windows = CGWindowListCopyWindowInfo(.excludeDesktopElements, kCGNullWindowID)
                as? [[String: Any]] else { return nil }
            var frames: [UInt32: CGRect] = [:]
            for window in windows {
                guard window["kCGWindowOwnerPID"] as? pid_t == pid,
                      window["kCGWindowLayer"] as? Int == 0,
                      let id = window["kCGWindowNumber"] as? UInt32,
                      let bounds = window["kCGWindowBounds"] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                      frame.width > 0, frame.height > 0
                else { continue }
                frames[id] = frame
            }
            return frames
        }

        private static func webArea(pid: pid_t, frame: CGRect) -> CGRect? {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.1)
            _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            let windows = attribute(app, "AXWindows") as? [AXUIElement] ?? []
            let matches = windows.filter { window in
                bounds(window).map { LiveCDPInput.matches($0, frame) } == true
            }
            guard matches.count == 1, let window = matches.first else { return nil }
            let areas = webAreas(window, depth: 0).filter { frame.insetBy(dx: -1, dy: -1).contains($0) }
            return areas.count == 1 ? areas.first : nil
        }

        private static func webAreas(_ element: AXUIElement, depth: Int) -> [CGRect] {
            guard depth < 10 else { return [] }
            let role = attribute(element, "AXRole") as? String
            if role == "AXWebArea" {
                return bounds(element).map { [$0] } ?? []
            }
            guard role != "AXToolbar", role != "AXMenuBar", role != "AXTabGroup" else { return [] }
            let children = attribute(element, "AXChildren") as? [AXUIElement] ?? []
            return children.flatMap { webAreas($0, depth: depth + 1) }
        }

        private static func bounds(_ element: AXUIElement) -> CGRect? {
            guard let position = attribute(element, "AXPosition"),
                  CFGetTypeID(position) == AXValueGetTypeID(),
                  let size = attribute(element, "AXSize"), CFGetTypeID(size) == AXValueGetTypeID()
            else { return nil }
            var origin = CGPoint.zero
            var dimensions = CGSize.zero
            // swiftlint:disable:next force_cast
            guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
                  // swiftlint:disable:next force_cast
                  AXValueGetValue(size as! AXValue, .cgSize, &dimensions)
            else { return nil }
            return CGRect(origin: origin, size: dimensions)
        }

        private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
    }
#endif
