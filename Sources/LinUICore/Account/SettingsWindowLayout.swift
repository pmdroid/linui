import Foundation

/// How tall the Settings window's content may be (PAS-3081).
///
/// The content no longer grows to fit the selected tab. It has one height
/// for every tab: the one the user last resized it to (or `defaultHeight`),
/// kept within the screen's visible frame. Longer tabs scroll.
public struct SettingsWindowLayout: Equatable, Sendable {
    /// Where the height the user last resized the window to is stored.
    public static let heightKey = "settings.windowHeight"
    public static let defaultHeight = 600.0
    public static let minHeight = 320.0
    /// Title bar plus tab toolbar, used until the window is on screen and
    /// its real chrome can be measured.
    public static let fallbackChromeHeight = 80.0

    /// The tallest the content can be: the visible screen height (no menu
    /// bar, no Dock) less the window's title bar and tab bar.
    public let maxHeight: Double

    /// - Parameters:
    ///   - visibleHeight: the height of `NSScreen.visibleFrame` of the
    ///     screen the window is on.
    ///   - chromeHeight: the window's frame height less its content height.
    public init(visibleHeight: Double, chromeHeight: Double = fallbackChromeHeight) {
        maxHeight = max(Self.minHeight, visibleHeight - max(chromeHeight, 0))
    }

    /// The content height to open with: the stored one, or the default when
    /// nothing is stored, within `minHeight...maxHeight`.
    public func height(stored: Double) -> Double {
        let wanted = stored.isFinite && stored > 0 ? stored : Self.defaultHeight
        return min(max(wanted, Self.minHeight), maxHeight)
    }

    /// A window frame no taller than `visible` that stays inside it
    /// vertically; heights and origins in AppKit screen points.
    public static func clamp(
        frameMinY: Double,
        frameHeight: Double,
        visibleMinY: Double,
        visibleHeight: Double
    ) -> (minY: Double, height: Double) {
        let height = min(frameHeight, visibleHeight)
        let top = visibleMinY + visibleHeight
        let minY = max(visibleMinY, min(frameMinY, top - height))
        return (minY, height)
    }
}
