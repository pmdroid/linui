import Foundation

/// A window of a running app, as the capture backend reports it.
public struct LiveWindowInfo: Identifiable, Hashable, Sendable {
    /// The window server's id (`CGWindowID`). It changes when the app
    /// relaunches.
    public var id: UInt32
    public var pid: Int32
    public var title: String
    /// False while it is minimized, hidden or on another Space.
    public var isOnScreen: Bool
    /// Size in points.
    public var width: Double
    public var height: Double
    /// Window level. Document windows are 0; menus, panels and overlays are higher.
    public var layer: Int
    /// Top-left corner in global screen points, in the CoreGraphics space
    /// (`SCWindow.frame`, `CGWindowListCopyWindowInfo` bounds, `CGEvent`
    /// locations): origin at the top left of the main display, y down. Not
    /// AppKit's bottom-left space.
    public var originX: Double
    public var originY: Double

    public init(
        id: UInt32,
        pid: Int32,
        title: String,
        isOnScreen: Bool,
        width: Double,
        height: Double,
        layer: Int = 0,
        originX: Double = 0,
        originY: Double = 0
    ) {
        self.id = id
        self.pid = pid
        self.title = title
        self.isOnScreen = isOnScreen
        self.width = width
        self.height = height
        self.layer = layer
        self.originX = originX
        self.originY = originY
    }
}

/// The window the user picked for a watched app. The title finds it again
/// after the app relaunched and the id changed.
public struct LiveWindowPick: Hashable, Sendable, Codable {
    public var windowID: UInt32
    public var title: String

    public init(windowID: UInt32, title: String) {
        self.windowID = windowID
        self.title = title
    }

    public init(_ window: LiveWindowInfo) {
        self.init(windowID: window.id, title: window.title)
    }
}

/// Which window of an app to show.
public enum LiveWindowChoice: Equatable, Sendable {
    case window(LiveWindowInfo)
    /// The window (the picked one, or the app's only one) is minimized,
    /// hidden or on another Space, so it has nothing to show.
    case minimized(LiveWindowInfo)
    /// Several windows are on screen and none was picked, or the picked one
    /// closed: the user picks one.
    case choose([LiveWindowInfo], pickClosed: Bool)
    /// The app has no window to show. `pickClosed`: the picked one closed.
    case none(pickClosed: Bool)
}

/// Picks an app's window. Free of ScreenCaptureKit, so it is tested without a display.
public enum LiveWindowChooser {
    /// Smaller windows are tooltips, status items and helper windows.
    public static let minimumSide = 60.0

    /// The app's document windows, on screen first, then by title.
    public static func usable(_ windows: [LiveWindowInfo], pid: Int32) -> [LiveWindowInfo] {
        windows
            .filter { $0.pid == pid && isDocumentWindow($0) }
            .sorted { lhs, rhs in
                if lhs.isOnScreen != rhs.isOnScreen {
                    return lhs.isOnScreen
                }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    /// A normal window (level 0) large enough to be a document window.
    public static func isDocumentWindow(_ window: LiveWindowInfo) -> Bool {
        window.layer == 0 && window.width >= minimumSide && window.height >= minimumSide
    }

    /// The picked window while it is still there (by id, then by title);
    /// otherwise the only window on screen.
    public static func choose(
        from windows: [LiveWindowInfo],
        pid: Int32,
        pick: LiveWindowPick?
    ) -> LiveWindowChoice {
        let usable = usable(windows, pid: pid)
        if let pick {
            let same = usable.first { $0.id == pick.windowID }
                ?? usable.first { !pick.title.isEmpty && $0.title == pick.title }
            if let same {
                return same.isOnScreen ? .window(same) : .minimized(same)
            }
        }
        let pickClosed = pick != nil
        let visible = usable.filter(\.isOnScreen)
        switch visible.count {
        case 1:
            return .window(visible[0])
        case 0:
            if let hidden = usable.first {
                return .minimized(hidden)
            }
            return .none(pickClosed: pickClosed)
        default:
            return .choose(visible, pickClosed: pickClosed)
        }
    }
}

/// The size a stream captures at, in pixels.
public struct LivePixelSize: Hashable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// No side is captured larger than this.
    public static let maxSide = 2560

    /// The window's aspect ratio fitted into the panel's tile (points times
    /// `scale`), never larger than the window itself at `scale`, nor than
    /// `maxSide`. Sides are even, at least 2.
    public static func fitting(
        windowWidth: Double,
        windowHeight: Double,
        boxWidth: Double,
        boxHeight: Double,
        scale: Double
    ) -> LivePixelSize {
        let box = (width: max(boxWidth, 1), height: max(boxHeight, 1))
        let window = windowWidth > 0 && windowHeight > 0
            ? (width: windowWidth, height: windowHeight)
            : box
        var factor = min(box.width / window.width, box.height / window.height, 1) * max(scale, 1)
        let largest = max(window.width, window.height) * factor
        if largest > Double(maxSide) {
            factor *= Double(maxSide) / largest
        }
        return LivePixelSize(width: even(window.width * factor), height: even(window.height * factor))
    }

    /// True when either side differs by more than 10 %: worth reconfiguring
    /// the stream for.
    public func differsNoticeably(from other: LivePixelSize) -> Bool {
        func apart(_ lhs: Int, _ rhs: Int) -> Bool {
            Double(abs(lhs - rhs)) > Double(max(lhs, rhs)) * 0.1
        }
        return apart(width, other.width) || apart(height, other.height)
    }

    private static func even(_ value: Double) -> Int {
        max(2, Int(value.rounded()) & ~1)
    }
}
