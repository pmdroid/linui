import Foundation

/// Per-stream frame measurements for the Live Input Diagnostics panel
/// (PAS-3223), so the Metal path can be compared with the CPU path it
/// replaced. Times are seconds on the host clock, the clock
/// ScreenCaptureKit stamps its sample buffers with.
public struct LiveFrameStats: Equatable, Sendable, Codable {
    /// `LiveCaptureProfile.name` of the stream.
    public var path: String
    public var pixelWidth = 0
    public var pixelHeight = 0
    /// Complete frames that reached the main actor.
    public var frames = 0
    /// Frames the picture drew (Metal path only; SwiftUI draws the CPU one).
    public var drawn = 0
    /// Frames per second arriving, over the last `window` frames.
    public var framesPerSecond = 0.0
    /// Work on the capture queue per frame: the `CGImage` conversion on the
    /// CPU path, next to nothing on the Metal one.
    public var handlerMilliseconds = 0.0
    /// From the frame's presentation time to its arrival on the main actor.
    public var deliveryMilliseconds = 0.0
    /// Main-actor time to encode one draw, waiting for a drawable included.
    public var drawMilliseconds = 0.0

    /// Arrival times of the latest frames, oldest first.
    private var arrivals: [Double] = []
    private static let window = 30
    /// Weight of the newest sample in the running averages.
    private static let smoothing = 0.1

    public init(path: String) {
        self.path = path
    }

    private enum CodingKeys: String, CodingKey {
        case path, pixelWidth, pixelHeight, frames, drawn, framesPerSecond
        case handlerMilliseconds, deliveryMilliseconds, drawMilliseconds
    }

    /// A frame of `width` × `height` pixels arrived at `now`; it was stamped
    /// `presentedAt` and took `handlerSeconds` on the capture queue.
    public mutating func recordFrame(
        width: Int,
        height: Int,
        now: Double,
        presentedAt: Double?,
        handlerSeconds: Double
    ) {
        pixelWidth = width
        pixelHeight = height
        frames += 1
        arrivals.append(now)
        if arrivals.count > Self.window {
            arrivals.removeFirst(arrivals.count - Self.window)
        }
        if let first = arrivals.first, let last = arrivals.last, last > first {
            framesPerSecond = Double(arrivals.count - 1) / (last - first)
        }
        handlerMilliseconds = Self.average(handlerMilliseconds, handlerSeconds * 1000, count: frames)
        if let presentedAt, now >= presentedAt {
            deliveryMilliseconds = Self.average(
                deliveryMilliseconds,
                (now - presentedAt) * 1000,
                count: frames
            )
        }
    }

    public mutating func recordDraw(seconds: Double) {
        drawn += 1
        drawMilliseconds = Self.average(drawMilliseconds, seconds * 1000, count: drawn)
    }

    /// One line for the panel.
    public var summary: String {
        var line = path + String(
            format: " · %d×%d · %.1f fps · handler %.2f ms · delivery %.1f ms",
            pixelWidth, pixelHeight, framesPerSecond, handlerMilliseconds, deliveryMilliseconds
        )
        if drawn > 0 {
            line += String(format: " · draw %.2f ms (%d/%d drawn)", drawMilliseconds, drawn, frames)
        }
        return line
    }

    private static func average(_ current: Double, _ sample: Double, count: Int) -> Double {
        count <= 1 ? sample : current + (sample - current) * smoothing
    }
}
