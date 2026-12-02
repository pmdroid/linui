#if os(macOS)
    import AppKit
    import ApplicationServices
    import LinUICore

    enum LiveProbeTier: String, CaseIterable {
        case plainPID = "Plain postToPid"
        case windowPID = "Window-number postToPid"
        case skyLight = "SkyLight"
        case ax = "AX Press"
        case cdp = "CDP"
    }

    enum LiveProbeAction: String, CaseIterable {
        case click = "Click"
        case doubleClick = "Double-click"
        case drag = "Drag"
        case scroll = "Scroll down"
        case rightClick = "Right-click"
        case typing = "Type x"
        case shortcut = "Command-F"

        func events(at point: CGPoint, end: CGPoint?) -> [LiveInputEvent] {
            switch self {
            case .typing, .shortcut:
                let key = self == .typing ? LiveKey(keyCode: 7, characters: "x") : LiveKey(keyCode: 3)
                let flags = self == .shortcut ? CGEventFlags.maskCommand.rawValue : 0
                return [.init(kind: .keyDown(key), flags: flags), .init(kind: .keyUp(key), flags: flags)]
            case .scroll:
                return [.init(
                    kind: .scroll(.init(deltaX: 0, deltaY: -120, isPrecise: true)),
                    windowPoint: point
                )]
            default:
                let button: LiveMouseButton = self == .rightClick ? .right : .left
                var events: [LiveInputEvent] = []
                for count in 1 ... (self == .doubleClick ? 2 : 1) {
                    events.append(.init(kind: .mouseDown(button), windowPoint: point, clickCount: count))
                    if self == .drag, let end {
                        events.append(.init(kind: .mouseDragged(button), windowPoint: end, clickCount: count))
                    }
                    events.append(.init(kind: .mouseUp(button), windowPoint: end ?? point, clickCount: count))
                }
                return events
            }
        }
    }

    @MainActor
    final class LiveInputProbe {
        private let poster = LiveInputPoster()
        private let skyLight = LiveInputSkyLight()

        func send(
            _ events: [LiveInputEvent], action: LiveProbeAction, tier: LiveProbeTier, target: LiveInputTarget
        ) async -> LiveInputResult {
            if tier == .cdp {
                return await browser(events, target: target)
            }
            guard poster.accessibilityTrusted() else { return .skipped("accessibility-not-granted") }
            if tier == .ax {
                return accessibilityPress(action == .click ? events.first : nil, target: target)
            }
            return postEvents(events, tier: tier, target: target)
        }

        private func postEvents(
            _ events: [LiveInputEvent], tier: LiveProbeTier, target: LiveInputTarget
        ) -> LiveInputResult {
            if tier == .skyLight && !skyLight.available {
                return .skipped("private-api-unavailable")
            }
            if tier == .skyLight && events.contains(where: { !$0.isMouse }) {
                return .skipped("skylight-pointer-only")
            }
            let source = CGEventSource(stateID: .hidSystemState)
            var prepared: [(CGEvent, CGPoint)] = []
            for event in events {
                let local = event.windowPoint
                let location = local.map { poster.pointerLocation($0, target: target, allowCovered: true) }
                if let location, location.point == nil {
                    return .skipped(location.reason)
                }
                guard let output = poster.makeEvent(event, pointerLocation: location?.point, source: source)
                else {
                    return .failed("event-creation")
                }
                prepared.append((output, local ?? .zero))
            }
            if tier == .skyLight, !skyLight.focus(target) {
                return .skipped("focus-without-raise-failed")
            }
            for (event, local) in prepared {
                if tier == .plainPID {
                    event.postToPid(target.pid)
                } else {
                    skyLight.post(event, to: target, localPoint: local, privately: tier == .skyLight)
                }
            }
            return .ok
        }

        private func accessibilityPress(
            _ event: LiveInputEvent?,
            target: LiveInputTarget
        ) -> LiveInputResult {
            guard let event else { return .skipped("ax-click-only") }
            var global: CGPoint?
            switch poster.accessibilityMatch(event, target: target, globalPoint: &global) {
            case let .skipped(reason):
                return .skipped(reason)
            case let .element(element):
                let result = AXUIElementPerformAction(element, "AXPress" as CFString)
                return result == .success ? .ok : .failed("ax-press-\(result.rawValue)")
            }
        }

        private func browser(_ events: [LiveInputEvent], target: LiveInputTarget) async -> LiveInputResult {
            guard UserDefaults.standard.bool(forKey: LiveCDPInput.enabledKey) else {
                return .skipped("cdp-disabled")
            }
            guard let endpoint = LiveCDPPointer.endpoint(for: target.pid) else {
                return .skipped("cdp-unsupported-app")
            }
            guard events.allSatisfy(\.isMouse) else { return .skipped("cdp-pointer-only") }
            var page: String?
            do {
                for event in events {
                    page = try await LiveCDPPointer.dispatch(
                        event, to: target, endpoint: endpoint, pinnedPage: page,
                        stillInteracting: { UserDefaults.standard.bool(forKey: LiveCDPInput.enabledKey) }
                    )
                    if case .mouseUp = event.kind {
                        page = nil
                    }
                }
                return .ok
            } catch let error as LiveCDPConnection.Failure {
                return error == .rejected ? .failed(error.rawValue) : .skipped(error.rawValue)
            } catch {
                return .failed("cdp-connection")
            }
        }
    }
#endif
