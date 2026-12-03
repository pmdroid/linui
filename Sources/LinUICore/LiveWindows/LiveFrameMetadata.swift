#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation

/// ScreenCaptureKit's per-frame scaling metadata (`SCStreamFrameInfo`
/// `contentRect`, `scaleFactor`, `contentScale`), kept with the frame so the
/// picture and the click mapping can use the content rectangle the stream
/// actually drew instead of assuming a centered fit.
public struct LiveFrameMetadata: Equatable, Sendable {
    public var contentRect: CGRect?
    public var scaleFactor: Double?
    public var contentScale: Double?

    public init(contentRect: CGRect? = nil, scaleFactor: Double? = nil, contentScale: Double? = nil) {
        self.contentRect = contentRect
        self.scaleFactor = scaleFactor
        self.contentScale = contentScale
    }

    /// The window's content in image pixels, or nil when the metadata is
    /// missing or doesn't fit the frame (see `LiveStreamGeometry.frameContentRect`).
    public func pixelRect(imageSize: CGSize, windowSize: CGSize) -> CGRect? {
        LiveStreamGeometry.frameContentRect(
            contentRect: contentRect,
            scaleFactor: scaleFactor,
            imageSize: imageSize,
            windowSize: windowSize
        )
    }

    /// For traces: `rect@scale×content`, or "—".
    public var summary: String {
        guard let rect = contentRect else {
            return "—"
        }
        let scale = scaleFactor.map { String($0) } ?? "?"
        let content = contentScale.map { String($0) } ?? "?"
        return "(\(rect.minX),\(rect.minY),\(rect.width),\(rect.height))@\(scale)x\(content)"
    }
}
