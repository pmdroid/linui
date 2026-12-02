import Foundation

/// Converts wheel lines and accumulated trackpad points into PID-routed arrow keys.
public struct LiveScrollKeys {
    private var windowID: UInt32?
    private var remainderX = 0.0
    private var remainderY = 0.0

    public init() {}

    public mutating func consume(_ scroll: LiveScroll, windowID: UInt32) -> [UInt16] {
        if self.windowID != windowID || !scroll.isPrecise || scroll.phase & 1 != 0 {
            self.windowID = windowID
            remainderX = 0
            remainderY = 0
        }
        let pointsPerLine = scroll.isPrecise ? 24.0 : 1.0
        let horizontal = Self.steps(scroll.deltaX / pointsPerLine, remainder: &remainderX)
        let vertical = Self.steps(scroll.deltaY / pointsPerLine, remainder: &remainderY)
        return Array(repeating: vertical > 0 ? 126 : 125, count: abs(vertical))
            + Array(repeating: horizontal > 0 ? 123 : 124, count: abs(horizontal))
    }

    private static func steps(_ delta: Double, remainder: inout Double) -> Int {
        guard delta.isFinite else { return 0 }
        let lines = remainder + delta
        remainder = lines.truncatingRemainder(dividingBy: 1)
        return Int(min(max(lines, -8), 8))
    }
}
