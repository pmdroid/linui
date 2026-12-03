#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation

/// How a live picture is scaled in its view.
public enum LiveZoom: Hashable, Sendable, Codable {
    /// The whole window fits the view, centered (letterboxed).
    case fit
    /// View points per window point: 1 is 100 %, one window point to one
    /// point on screen, whatever either display's Retina scale.
    case scale(Double)

    public static let actualSize = LiveZoom.scale(1)
    public static let minimumScale = 0.1
    public static let maximumScale = 4.0
    /// One + or − step.
    public static let step = 1.25

    public static func clamped(_ scale: Double) -> Double {
        guard scale.isFinite else {
            return 1
        }
        return min(max(scale, minimumScale), maximumScale)
    }
}

/// Where a live window's picture is drawn in its view, and which point of
/// the window each view point shows. Free of ScreenCaptureKit and AppKit, so
/// it is tested on Linux.
///
/// Three spaces are involved:
/// - **View points**: the picture's view (a panel tile or an overlay), top
///   left origin.
/// - **Window points**: the captured window, top left origin, the size
///   ScreenCaptureKit reports (`SCWindow.frame`).
/// - **Image pixels**: the frame the stream delivers. ScreenCaptureKit
///   scales the window into it keeping the aspect ratio, so while the
///   window's shape differs from the stream's (it was resized since the
///   stream was configured) the window sits letterboxed inside the frame.
///
/// The Retina scale of either display doesn't enter the mapping: both the
/// view and the window are in points, and the frame's pixel density only
/// changes `imageRect`, not where the window's content is drawn.
public struct LiveStreamGeometry: Equatable, Sendable {
    public var viewSize: CGSize
    public var windowSize: CGSize
    /// The current frame's size in pixels. Nil: none yet, or assume it has
    /// the window's shape.
    public var imageSize: CGSize?
    /// Where the window's content sits in the frame, in image pixels, as
    /// ScreenCaptureKit reported it for the frame (see `frameContentRect(…)`).
    /// Nil: assume it is aspect-fitted and centered.
    public var frameContentRect: CGRect?
    public var zoom: LiveZoom
    /// How far the view is scrolled into a picture larger than the view, in
    /// view points. Clamped when used.
    public var pan: CGPoint

    public init(
        viewSize: CGSize,
        windowSize: CGSize,
        imageSize: CGSize? = nil,
        frameContentRect: CGRect? = nil,
        zoom: LiveZoom = .fit,
        pan: CGPoint = .zero
    ) {
        self.viewSize = viewSize
        self.windowSize = windowSize
        self.imageSize = imageSize
        self.frameContentRect = frameContentRect
        self.zoom = zoom
        self.pan = pan
    }

    // MARK: Layout

    /// The view, at least a point on each side.
    private var view: CGSize {
        CGSize(width: max(viewSize.width, 1), height: max(viewSize.height, 1))
    }

    /// The window's size, or the frame's, or the view's while neither is known.
    private var window: CGSize {
        if Self.isUsable(windowSize) {
            return windowSize
        }
        if let imageSize, Self.isUsable(imageSize) {
            return imageSize
        }
        return view
    }

    /// The scale at which the whole window fits the view.
    public var fitScale: Double {
        min(Double(view.width / window.width), Double(view.height / window.height))
    }

    /// View points per window point.
    public var scale: Double {
        switch zoom {
        case .fit:
            fitScale
        case let .scale(value):
            LiveZoom.clamped(value)
        }
    }

    /// The window's size in the view.
    public var contentSize: CGSize {
        CGSize(width: window.width * scale, height: window.height * scale)
    }

    /// How far the picture can be scrolled: zero on an axis where it fits.
    public var maximumPan: CGPoint {
        let content = contentSize
        return CGPoint(x: max(content.width - view.width, 0), y: max(content.height - view.height, 0))
    }

    /// `pan` kept inside `maximumPan`.
    public var clampedPan: CGPoint {
        let limit = maximumPan
        return CGPoint(x: min(max(pan.x, 0), limit.x), y: min(max(pan.y, 0), limit.y))
    }

    /// Where the window's content is drawn, in view points. Centered on an
    /// axis where it is smaller than the view (the letterbox), scrolled by
    /// `pan` where it is larger.
    public var contentRect: CGRect {
        let content = contentSize
        let offset = clampedPan
        let originX = content.width < view.width ? (view.width - content.width) / 2 : -offset.x
        let originY = content.height < view.height ? (view.height - content.height) / 2 : -offset.y
        return CGRect(x: originX, y: originY, width: content.width, height: content.height)
    }

    /// Where the whole frame is drawn, in view points, so that the window's
    /// part of it lands on `contentRect`. Larger than `contentRect` while the
    /// frame letterboxes the window; the view clips the bars.
    public var imageRect: CGRect {
        let content = contentRect
        guard let imageSize, Self.isUsable(imageSize) else {
            return content
        }
        let inImage = frameContentRect.flatMap {
            Self.isUsable($0.size) && CGRect(origin: .zero, size: imageSize).insetBy(dx: -1, dy: -1)
                .contains($0)
                ? $0 : nil
        } ?? Self.aspectFit(window, in: imageSize)
        guard inImage.width > 0 else {
            return content
        }
        let pointsPerPixel = content.width / inImage.width
        return CGRect(
            x: content.minX - inImage.minX * pointsPerPixel,
            y: content.minY - inImage.minY * pointsPerPixel,
            width: imageSize.width * pointsPerPixel,
            height: imageSize.height * pointsPerPixel
        )
    }

    // MARK: Mapping

    /// The window point under a view point. Nil outside the window's content
    /// (the letterbox bars, or past its edges).
    public func windowPoint(at viewPoint: CGPoint) -> CGPoint? {
        let point = unclampedWindowPoint(at: viewPoint)
        let size = window
        guard point.x >= 0, point.y >= 0, point.x <= size.width, point.y <= size.height else {
            return nil
        }
        return point
    }

    /// The window point under a view point, kept on the window: for a drag
    /// that leaves the picture.
    public func clampedWindowPoint(at viewPoint: CGPoint) -> CGPoint {
        let point = unclampedWindowPoint(at: viewPoint)
        let size = window
        return CGPoint(x: min(max(point.x, 0), size.width), y: min(max(point.y, 0), size.height))
    }

    /// Where a window point is drawn in the view.
    public func viewPoint(at windowPoint: CGPoint) -> CGPoint {
        let content = contentRect
        let scale = scale
        return CGPoint(x: content.minX + windowPoint.x * scale, y: content.minY + windowPoint.y * scale)
    }

    private func unclampedWindowPoint(at viewPoint: CGPoint) -> CGPoint {
        let content = contentRect
        let scale = scale
        return CGPoint(x: (viewPoint.x - content.minX) / scale, y: (viewPoint.y - content.minY) / scale)
    }

    /// A window point in global screen points (CoreGraphics space, the one
    /// `CGEvent` locations use), for a window whose top-left corner is at
    /// `windowOrigin` in that space.
    public static func screenPoint(_ windowPoint: CGPoint, windowOrigin: CGPoint) -> CGPoint {
        CGPoint(x: windowOrigin.x + windowPoint.x, y: windowOrigin.y + windowPoint.y)
    }

    /// Maps a top-left window point into Quartz global display coordinates.
    /// Pass nil when the window is absent from the current on-screen window list.
    public static func pointerLocation(
        _ windowPoint: CGPoint,
        onScreenWindowBounds: CGRect?,
        displayBounds: [CGRect]
    ) -> CGPoint? {
        guard let bounds = onScreenWindowBounds, !bounds.isEmpty else {
            return nil
        }
        let location = screenPoint(windowPoint, windowOrigin: bounds.origin)
        guard bounds.contains(location), displayBounds.contains(where: { $0.contains(location) }) else {
            return nil
        }
        return location
    }

    /// Where a Quartz pointer location comes from, and why there is none.
    public struct PointerPlacement: Equatable, Sendable {
        public var point: CGPoint?
        /// Empty when `point` is set.
        public var reason: String
        /// The bounds came from the window's listing rather than the
        /// on-screen list.
        public var usedListedBounds: Bool
    }

    /// `pointerLocation(…)` with a reason, and optionally falling back to
    /// the window's own listing (`CGWindowListCopyWindowInfo` with
    /// `.optionIncludingWindow`) when it is absent from the on-screen list.
    /// The fallback skips the display check: the window may be on another
    /// Space or minimized, where no display shows it.
    public static func pointerPlacement(
        _ windowPoint: CGPoint,
        onScreenWindowBounds: CGRect?,
        listedWindowBounds: CGRect?,
        displayBounds: [CGRect],
        allowListedBounds: Bool
    ) -> PointerPlacement {
        if let onScreenWindowBounds, !onScreenWindowBounds.isEmpty {
            let location = pointerLocation(
                windowPoint, onScreenWindowBounds: onScreenWindowBounds, displayBounds: displayBounds
            )
            return PointerPlacement(
                point: location, reason: location == nil ? "point-outside-window" : "",
                usedListedBounds: false
            )
        }
        guard allowListedBounds, let bounds = listedWindowBounds, !bounds.isEmpty else {
            return PointerPlacement(point: nil, reason: "target-not-on-screen", usedListedBounds: false)
        }
        let location = screenPoint(windowPoint, windowOrigin: bounds.origin)
        guard bounds.contains(location) else {
            return PointerPlacement(point: nil, reason: "point-outside-window", usedListedBounds: true)
        }
        return PointerPlacement(point: location, reason: "", usedListedBounds: true)
    }

    /// The window's content rectangle in image pixels from a frame's
    /// `SCStreamFrameInfo` attachments, or nil when it can't be trusted.
    ///
    /// Apple documents `contentRect` without its unit, so both readings are
    /// tried: as pixels, and as points times `scaleFactor`. A reading is
    /// accepted only if it lies in the frame, has the window's shape (2 %),
    /// and, as `scalesToFit` with `preservesAspectRatio` draws it, spans the
    /// frame on at least one axis.
    public static func frameContentRect(
        contentRect: CGRect?,
        scaleFactor: Double?,
        imageSize: CGSize,
        windowSize: CGSize
    ) -> CGRect? {
        guard let contentRect, isUsable(contentRect.size), isUsable(imageSize) else {
            return nil
        }
        var candidates = [contentRect]
        if let scaleFactor, scaleFactor.isFinite, scaleFactor > 0, scaleFactor != 1 {
            let factor = CGFloat(scaleFactor)
            candidates.append(CGRect(
                x: contentRect.minX * factor, y: contentRect.minY * factor,
                width: contentRect.width * factor, height: contentRect.height * factor
            ))
        }
        let frame = CGRect(origin: .zero, size: imageSize).insetBy(dx: -1, dy: -1)
        return candidates.first { rect in
            guard frame.contains(rect) else {
                return false
            }
            if isUsable(windowSize) {
                let shape = (rect.width / rect.height) / (windowSize.width / windowSize.height)
                guard abs(shape - 1) <= 0.02 else {
                    return false
                }
            }
            return abs(rect.width - imageSize.width) <= 2 || abs(rect.height - imageSize.height) <= 2
        }
    }

    /// Converts a rectangle between AppKit's global space (origin at the
    /// bottom left of the main display, y up) and CoreGraphics' (top left,
    /// y down). The same formula goes both ways.
    public static func flipped(_ rect: CGRect, mainDisplayHeight: Double) -> CGRect {
        CGRect(
            x: rect.minX,
            y: CGFloat(mainDisplayHeight) - rect.minY - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    // MARK: Zoom and pan

    /// The same picture at another zoom, keeping the window point under
    /// `anchor` (the view's center when nil) where it is.
    public func zoomed(to newZoom: LiveZoom, anchor: CGPoint? = nil) -> LiveStreamGeometry {
        var next = self
        next.zoom = newZoom
        next.pan = .zero
        guard case .scale = newZoom else {
            return next
        }
        let point = anchor ?? CGPoint(x: view.width / 2, y: view.height / 2)
        let windowPoint = unclampedWindowPoint(at: point)
        let scale = next.scale
        next.pan = CGPoint(x: windowPoint.x * scale - point.x, y: windowPoint.y * scale - point.y)
        next.pan = next.clampedPan
        return next
    }

    /// Zooms by a factor of the current scale (a pinch, or `LiveZoom.step`
    /// for +, its inverse for −).
    public func zoomed(by factor: Double, anchor: CGPoint? = nil) -> LiveStreamGeometry {
        zoomed(to: .scale(LiveZoom.clamped(scale * factor)), anchor: anchor)
    }

    /// Scrolls a picture larger than the view by `delta` view points.
    public func panned(byX deltaX: Double, y deltaY: Double) -> LiveStreamGeometry {
        var next = self
        let start = clampedPan
        next.pan = CGPoint(x: start.x + deltaX, y: start.y + deltaY)
        next.pan = next.clampedPan
        return next
    }

    // MARK: Capture size

    /// The box, in view points, the stream's resolution should fill: the
    /// view when the whole window fits, or the window at the zoom's scale
    /// (the part scrolled out of view included, so panning needs no new
    /// stream). `LivePixelSize.fitting` turns it into pixels.
    public static func captureBox(
        windowWidth: Double,
        windowHeight: Double,
        viewWidth: Double,
        viewHeight: Double,
        zoom: LiveZoom
    ) -> (width: Double, height: Double) {
        guard case let .scale(value) = zoom, windowWidth > 0, windowHeight > 0 else {
            return (viewWidth, viewHeight)
        }
        let scale = LiveZoom.clamped(value)
        return (windowWidth * scale, windowHeight * scale)
    }

    /// `size` scaled to fit `box` keeping its aspect ratio, centered.
    public static func aspectFit(_ size: CGSize, in box: CGSize) -> CGRect {
        guard isUsable(size), isUsable(box) else {
            return CGRect(origin: .zero, size: box)
        }
        let factor = min(box.width / size.width, box.height / size.height)
        let fitted = CGSize(width: size.width * factor, height: size.height * factor)
        return CGRect(
            x: (box.width - fitted.width) / 2,
            y: (box.height - fitted.height) / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    private static func isUsable(_ size: CGSize) -> Bool {
        size.width > 0 && size.height > 0 && size.width.isFinite && size.height.isFinite
    }
}
