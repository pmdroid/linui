import Foundation

public enum LiveCDPInput {
    public static let enabledKey = "experimental.liveWindows.exactBrowserInput"
    public static let chromePort = 9222
    public static let electronPort = 9223

    public static func rejection(
        enabled: Bool,
        hasEndpoint: Bool,
        selection: LiveInputTier,
        delivery: LiveInputDelivery
    ) -> String? {
        guard enabled else { return "cdp-disabled" }
        guard hasEndpoint else { return "cdp-unsupported-app" }
        if selection == .auto, delivery == .raiseWindow {
            return "cdp-foreground-requested"
        }
        return nil
    }

    public static func matches(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 1 && abs(lhs.minY - rhs.minY) <= 1
            && abs(lhs.width - rhs.width) <= 1 && abs(lhs.height - rhs.height) <= 1
    }

    /// The native web area is in screen points. CDP input uses viewport CSS pixels.
    public static func viewportPoint(_ point: CGPoint, in area: CGRect, cssSize: CGSize) -> CGPoint? {
        guard area.contains(point), cssSize.width > 0, cssSize.height > 0 else {
            return nil
        }
        let scale = area.height / cssSize.height
        // Allow CSS-pixel rounding while rejecting mismatched or clipped web areas.
        guard abs(cssSize.width * scale - area.width) <= max(2, scale) else {
            return nil
        }
        return CGPoint(
            x: (point.x - area.minX) * cssSize.width / area.width,
            y: (point.y - area.minY) * cssSize.height / area.height
        )
    }

    public static func mouseParameters(
        _ event: LiveInputEvent,
        at point: CGPoint,
        scale: Double
    ) -> [String: Any]? {
        var params: [String: Any] = ["x": point.x, "y": point.y]
        let modifiers = event.flags
        params["modifiers"] = ((modifiers >> 19) & 1) | ((modifiers >> 17) & 2)
            | ((modifiers >> 15) & 4) | ((modifiers >> 17) & 8)
        switch event.kind {
        case let .mouseDown(button):
            params["type"] = "mousePressed"
            return withButton(button, pressed: true, count: max(1, event.clickCount), params: params)
        case let .mouseUp(button):
            params["type"] = "mouseReleased"
            return withButton(button, pressed: false, count: max(1, event.clickCount), params: params)
        case let .mouseDragged(button):
            params["type"] = "mouseMoved"
            return withButton(button, pressed: true, count: 0, params: params)
        case .mouseMoved:
            params["type"] = "mouseMoved"
            params["buttons"] = 0
        case let .scroll(scroll):
            let multiplier = (scroll.isPrecise ? 1.0 : 40.0) * scale
            params["type"] = "mouseWheel"
            params["deltaX"] = -scroll.deltaX * multiplier
            params["deltaY"] = -scroll.deltaY * multiplier
        default:
            return nil
        }
        return params
    }

    private static func withButton(
        _ button: LiveMouseButton,
        pressed: Bool,
        count: Int,
        params: [String: Any]
    ) -> [String: Any]? {
        let name: String
        let mask: Int
        switch button {
        case .left: (name, mask) = ("left", 1)
        case .right: (name, mask) = ("right", 2)
        case .other(2): (name, mask) = ("middle", 4)
        case .other(3): (name, mask) = ("back", 8)
        case .other(4): (name, mask) = ("forward", 16)
        case .other: return nil
        }
        var result = params
        result["button"] = count == 0 ? "none" : name
        result["buttons"] = pressed ? mask : 0
        result["clickCount"] = count
        return result
    }
}
