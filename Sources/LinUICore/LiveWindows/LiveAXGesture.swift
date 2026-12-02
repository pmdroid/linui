import Foundation

/// Tracks each button until release so a pointer gesture stays with its original route.
@MainActor
public struct LiveAXGesture<Element> {
    public enum Match {
        case element(Element)
        case skipped(String)
    }

    private enum Owner {
        case pending(LiveInputEvent, Element, LiveInputTier)
        case pointer(LiveInputTier)
    }

    private var owners: [LiveMouseButton: Owner] = [:]
    private let sameElement: (Element, Element) -> Bool

    public init(sameElement: @escaping (Element, Element) -> Bool) {
        self.sameElement = sameElement
    }

    public mutating func reset() {
        owners.removeAll()
    }

    public mutating func route(
        _ event: LiveInputEvent,
        selection: LiveInputTier,
        match: () -> Match,
        press: (Element) -> LiveInputResult,
        pointer: (LiveInputEvent, LiveInputTier) -> LiveInputRouter.Decision
    ) -> LiveInputRouter.Decision {
        switch event.kind {
        case let .mouseDown(button):
            return routeDown(event, button: button, selection: selection, match: match, pointer: pointer)
        case let .mouseDragged(button):
            if case let .pending(down, _, route) = owners[button] {
                owners[button] = pointerOwner(after: fallback(
                    down,
                    route,
                    reason: "ax-drag",
                    pointer: pointer
                ))
                if route == .ax {
                    return fallback(event, route, reason: "ax-drag", pointer: pointer)
                }
            }
            return continuation(
                event,
                owner: owners[button],
                reason: "ax-drag",
                pointer: pointer
            )
        case let .mouseUp(button):
            let owner = owners.removeValue(forKey: button)
            if case let .pending(down, element, route) = owner {
                return release(
                    event,
                    down: down,
                    element: element,
                    selection: route,
                    match: match,
                    press: press,
                    pointer: pointer
                )
            }
            return continuation(
                event,
                owner: owner,
                reason: "ax-no-pending-click",
                pointer: pointer
            )
        default:
            return fallback(event, selection, reason: "ax-click-only", pointer: pointer)
        }
    }

    private mutating func routeDown(
        _ event: LiveInputEvent,
        button: LiveMouseButton,
        selection: LiveInputTier,
        match: () -> Match,
        pointer: (LiveInputEvent, LiveInputTier) -> LiveInputRouter.Decision
    ) -> LiveInputRouter.Decision {
        owners.removeValue(forKey: button)
        if selection != .ax, selection != .auto {
            let decision = pointer(event, selection)
            owners[button] = pointerOwner(after: decision)
            return decision
        }
        let reason: String
        if let rejection = eligibility(event, button: button) {
            reason = rejection
        } else {
            switch match() {
            case let .element(element):
                owners[button] = .pending(event, element, selection)
                return .init(tier: .ax, result: .skipped("ax-awaiting-release"), skips: [])
            case let .skipped(rejection):
                reason = rejection
            }
        }
        let decision = fallback(event, selection, reason: reason, pointer: pointer)
        owners[button] = pointerOwner(after: decision)
        return decision
    }

    private func pointerOwner(after decision: LiveInputRouter.Decision) -> Owner? {
        guard decision.result == .ok || decision.result == .queued, let tier = decision.tier else {
            return nil
        }
        return .pointer(tier)
    }

    private func release(
        _ event: LiveInputEvent,
        down: LiveInputEvent,
        element: Element,
        selection: LiveInputTier,
        match: () -> Match,
        press: (Element) -> LiveInputResult,
        pointer: (LiveInputEvent, LiveInputTier) -> LiveInputRouter.Decision
    ) -> LiveInputRouter.Decision {
        let reason: String
        if let rejection = eligibility(event, button: .left) {
            reason = rejection
        } else {
            switch match() {
            case let .element(released) where sameElement(released, element):
                return .init(tier: .ax, result: press(released), skips: [])
            case .element:
                reason = "ax-release-element-changed"
            case let .skipped(rejection):
                reason = rejection
            }
        }
        if selection == .ax {
            return fallback(event, selection, reason: reason, pointer: pointer)
        }
        let replay = fallback(down, selection, reason: reason, pointer: pointer)
        return continuation(event, owner: pointerOwner(after: replay), reason: reason, pointer: pointer)
    }

    private func continuation(
        _ event: LiveInputEvent,
        owner: Owner?,
        reason: String,
        pointer: (LiveInputEvent, LiveInputTier) -> LiveInputRouter.Decision
    ) -> LiveInputRouter.Decision {
        if case let .pointer(route) = owner {
            let decision = pointer(event, route)
            return .init(
                tier: decision.tier,
                result: decision.result,
                skips: ["ax:\(reason)"] + decision.skips
            )
        }
        return .init(tier: nil, result: .skipped("no-gesture-owner"), skips: ["ax:\(reason)"])
    }

    private func fallback(
        _ event: LiveInputEvent,
        _ selection: LiveInputTier,
        reason: String,
        pointer: (LiveInputEvent, LiveInputTier) -> LiveInputRouter.Decision
    ) -> LiveInputRouter.Decision {
        if selection == .ax {
            return .init(tier: nil, result: .skipped("no-eligible-tier"), skips: ["ax:\(reason)"])
        }
        let decision = pointer(event, selection)
        guard selection == .auto else {
            return decision
        }
        return .init(tier: decision.tier, result: decision.result, skips: ["ax:\(reason)"] + decision.skips)
    }

    private func eligibility(_ event: LiveInputEvent, button: LiveMouseButton) -> String? {
        if button != .left {
            return "ax-primary-click-only"
        }
        if event.clickCount > 1 {
            return "ax-single-click-only"
        }
        // Shift, Control, Option and Command can change a click's meaning.
        if event.flags & 0x001E_0000 != 0 {
            return "ax-modified-click"
        }
        if event.windowPoint == nil || event.isClamped {
            return "ax-point-outside-window"
        }
        return nil
    }
}
