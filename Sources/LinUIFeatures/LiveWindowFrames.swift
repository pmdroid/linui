#if os(macOS)
    import CoreGraphics
    import CoreImage
    import CoreMedia
    import CoreVideo
    import LinUICore
    import Observation
    import SwiftUI

    /// One captured frame on the Metal path: ScreenCaptureKit's
    /// IOSurface-backed pixel buffer, untouched. A Metal view wraps it as a
    /// texture through `CVMetalTextureCache` without copying it.
    public struct LiveFrameBuffer: @unchecked Sendable {
        public let pixelBuffer: CVPixelBuffer

        public init(_ pixelBuffer: CVPixelBuffer) {
            self.pixelBuffer = pixelBuffer
        }

        public var size: CGSize {
            CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        }
    }

    /// When a frame was stamped and how long the capture queue spent on it.
    public struct LiveFrameTiming: Sendable {
        public var presentedAt: Double?
        public var handlerSeconds: Double

        public init(presentedAt: Double? = nil, handlerSeconds: Double = 0) {
            self.presentedAt = presentedAt
            self.handlerSeconds = handlerSeconds
        }
    }

    /// The latest frame of each live window stream, by watched app id. The
    /// capture backend writes it, the Live windows panel draws it. Frames are
    /// only kept in memory, one per stream.
    ///
    /// On the Metal path (PAS-3223) a new frame changes nothing SwiftUI
    /// observes unless its pixel size or metadata changed: it goes straight
    /// to the views that `subscribe`d, so the panel isn't re-laid out at the
    /// stream's frame rate. Only the legacy CPU path publishes `images`.
    @MainActor
    @Observable
    public final class LiveWindowFrames {
        /// Frames as `CGImage`s, from the legacy CPU path only.
        public private(set) var images: [String: CGImage] = [:]
        /// The pixel size of each tile's latest frame, either path.
        public private(set) var frameSizes: [String: CGSize] = [:]
        /// ScreenCaptureKit's scaling metadata for each tile's latest frame.
        public private(set) var metadata: [String: LiveFrameMetadata] = [:]
        /// Streams running now. Frames that arrive after their stream stopped
        /// are dropped.
        @ObservationIgnored private var active: Set<String> = []
        @ObservationIgnored private var buffers: [String: LiveFrameBuffer] = [:]
        @ObservationIgnored private var sinks: [String: [UUID: @MainActor (LiveFrameBuffer) -> Void]] = [:]
        /// Measurements per running stream, for the diagnostics panel.
        @ObservationIgnored public private(set) var stats: [String: LiveFrameStats] = [:]
        @ObservationIgnored private let snapshotContext =
            CIContext(options: [.cacheIntermediates: false])

        public init() {}

        /// A stream for the tile started, captured the way `path` names.
        public func begin(_ tileID: String, path: String = LiveCaptureProfile.standard.name) {
            active.insert(tileID)
            stats[tileID] = LiveFrameStats(path: path)
        }

        /// A frame from the legacy CPU path.
        public func show(
            _ image: CGImage,
            metadata frameMetadata: LiveFrameMetadata = .init(),
            timing: LiveFrameTiming = .init(),
            for tileID: String
        ) {
            guard active.contains(tileID) else {
                return
            }
            images[tileID] = image
            accept(CGSize(width: image.width, height: image.height), frameMetadata, timing, for: tileID)
        }

        /// A frame from the Metal path: handed to the subscribed views.
        public func show(
            _ buffer: LiveFrameBuffer,
            metadata frameMetadata: LiveFrameMetadata = .init(),
            timing: LiveFrameTiming = .init(),
            for tileID: String
        ) {
            guard active.contains(tileID) else {
                return
            }
            buffers[tileID] = buffer
            if images[tileID] != nil {
                images[tileID] = nil
            }
            accept(buffer.size, frameMetadata, timing, for: tileID)
            for sink in Array((sinks[tileID] ?? [:]).values) {
                sink(buffer)
            }
        }

        private func accept(
            _ size: CGSize,
            _ frameMetadata: LiveFrameMetadata,
            _ timing: LiveFrameTiming,
            for tileID: String
        ) {
            if frameSizes[tileID] != size {
                frameSizes[tileID] = size
            }
            if metadata[tileID] != frameMetadata {
                metadata[tileID] = frameMetadata
            }
            stats[tileID]?.recordFrame(
                width: Int(size.width),
                height: Int(size.height),
                now: CMClockGetTime(CMClockGetHostTimeClock()).seconds,
                presentedAt: timing.presentedAt,
                handlerSeconds: timing.handlerSeconds
            )
        }

        /// The tile's latest Metal-path frame.
        public func buffer(for tileID: String) -> LiveFrameBuffer? {
            buffers[tileID]
        }

        /// Calls `sink` with every new Metal-path frame of the tile until
        /// `unsubscribe` is called with the returned token.
        public func subscribe(
            _ tileID: String,
            _ sink: @escaping @MainActor (LiveFrameBuffer) -> Void
        ) -> UUID {
            let token = UUID()
            sinks[tileID, default: [:]][token] = sink
            return token
        }

        public func unsubscribe(_ tileID: String, token: UUID) {
            sinks[tileID]?[token] = nil
            if sinks[tileID]?.isEmpty == true {
                sinks[tileID] = nil
            }
        }

        /// A view drew a frame of the tile in `seconds` of main-actor time.
        public func recordDraw(_ tileID: String, seconds: Double) {
            stats[tileID]?.recordDraw(seconds: seconds)
        }

        /// The tile's latest frame as a `CGImage`, converted on demand on
        /// the Metal path. For pixel comparisons and fallbacks, not drawing.
        public func snapshot(for tileID: String) -> CGImage? {
            if let image = images[tileID] {
                return image
            }
            guard let buffer = buffers[tileID] else {
                return nil
            }
            let image = CIImage(cvPixelBuffer: buffer.pixelBuffer)
            return snapshotContext.createCGImage(image, from: image.extent)
        }

        /// Where the tile's window sits in its latest frame, in pixels, when
        /// the `frameContentRect` tuning is on and the metadata fits the
        /// frame. Nil otherwise: the picture assumes a centered fit.
        public func contentRect(for tileID: String, windowSize: CGSize) -> CGRect? {
            guard LiveInputTuning.current().isOn(.frameContentRect), let size = frameSizes[tileID] else {
                return nil
            }
            return metadata[tileID]?.pixelRect(imageSize: size, windowSize: windowSize)
        }

        /// The tile's stream stopped: drops its frame. Subscribers stay, for
        /// the stream that replaces it.
        public func end(_ tileID: String) {
            active.remove(tileID)
            images[tileID] = nil
            buffers[tileID] = nil
            frameSizes[tileID] = nil
            metadata[tileID] = nil
            stats[tileID] = nil
        }
    }

    /// Shows the Live windows panel beside the content when Settings ›
    /// Experimental › Live windows is on. The bar between them sets the
    /// panel's width.
    struct LiveWindowsColumn: ViewModifier {
        @Environment(LiveWindowsController.self) private var liveWindows: LiveWindowsController?
        /// The panel's width when the drag started.
        @State private var dragStartWidth: Double?

        func body(content: Content) -> some View {
            HStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let liveWindows, liveWindows.showsPanel {
                    if liveWindows.isPanelExpanded {
                        widthSplitter(liveWindows)
                    } else {
                        Divider()
                    }
                    LiveWindowsPanel(liveWindows: liveWindows)
                }
            }
        }

        private func widthSplitter(_ liveWindows: LiveWindowsController) -> some View {
            LiveSplitter(axis: .horizontal) { translation in
                let start = dragStartWidth ?? liveWindows.layout.panelWidth
                dragStartWidth = start
                liveWindows.setPanelWidth(start - translation, save: false)
            } onEnd: {
                dragStartWidth = nil
                liveWindows.saveLayout()
            }
            .help("Drag to resize the Live windows panel")
        }
    }
#endif
