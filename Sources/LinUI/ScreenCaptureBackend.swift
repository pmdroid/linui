#if os(macOS)
    import AppKit
    import CoreGraphics
    import CoreImage
    import CoreMedia
    import CoreVideo
    import LinUICore
    import LinUIFeatures
    @preconcurrency import ScreenCaptureKit

    /// Settings › Experimental › Live windows on ScreenCaptureKit: one
    /// `SCStream` per watched app, on a `desktopIndependentWindow` filter.
    ///
    /// `LiveWindowsController` calls nothing here until the switch is on, so
    /// with it off no stream starts and macOS never asks for Screen Recording.
    @MainActor
    final class ScreenCaptureBackend: LiveWindowBackend {
        private let frames: LiveWindowFrames
        private var captures: [String: WindowCapture] = [:]

        init(frames: LiveWindowFrames) {
            self.frames = frames
        }

        func screenRecordingAllowed() -> Bool {
            CGPreflightScreenCaptureAccess()
        }

        func requestScreenRecording() -> Bool {
            CGRequestScreenCaptureAccess()
        }

        func content() async throws -> LiveWindowContent {
            var content = try await WindowCapture.listContent()
            // Regular apps have a Dock icon; agents and helpers don't.
            content.apps = content.apps.map { app in
                var app = app
                app.isRegular = NSRunningApplication(processIdentifier: app.pid)?.activationPolicy == .regular
                return app
            }
            return content
        }

        func startStream(
            _ request: LiveStreamRequest,
            onStop: @escaping @Sendable (String?) -> Void
        ) async throws {
            await stopStream(tileID: request.tileID)
            let tileID = request.tileID
            let frames = frames
            let profile = LiveCaptureProfile.current()
            let capture = WindowCapture(
                profile: profile,
                onFrame: { frame in
                    Task { @MainActor in
                        switch frame.content {
                        case let .buffer(buffer):
                            frames.show(buffer, metadata: frame.metadata, timing: frame.timing, for: tileID)
                        case let .image(image):
                            frames.show(image, metadata: frame.metadata, timing: frame.timing, for: tileID)
                        }
                    }
                },
                // The controller marks the tile failed, so its last frame
                // isn't drawn; the next start for the tile ends it.
                onStop: onStop
            )
            frames.begin(tileID, path: profile.name)
            do {
                try await capture.start(request)
            } catch {
                frames.end(tileID)
                throw error
            }
            captures[tileID] = capture
        }

        func resizeStream(tileID: String, size: LivePixelSize, framesPerSecond: Int) async {
            await captures[tileID]?.resize(size, framesPerSecond: framesPerSecond)
        }

        func stopStream(tileID: String) async {
            frames.end(tileID)
            guard let capture = captures.removeValue(forKey: tileID) else {
                return
            }
            await capture.stop()
        }

        /// Activates the app. Its frontmost window comes forward; raising a
        /// particular window of another app would need Accessibility access.
        func bringToFront(pid: Int32, windowID _: UInt32?) {
            guard let app = NSRunningApplication(processIdentifier: pid) else {
                return
            }
            NSApp.yieldActivation(to: app)
            _ = app.activate(from: .current, options: [])
        }
    }

    enum LiveCaptureError: LocalizedError {
        case windowGone

        var errorDescription: String? {
            switch self {
            case .windowGone:
                "The window is no longer open."
            }
        }
    }

    /// A frame's picture, as the capture profile hands it over.
    private enum LiveCapturedPicture {
        /// The Metal path: ScreenCaptureKit's buffer as is.
        case buffer(LiveFrameBuffer)
        /// The legacy CPU path.
        case image(CGImage)
    }

    /// One window's stream. All ScreenCaptureKit objects stay in here, off
    /// the main actor; the backend serializes start, resize and stop.
    private final class WindowCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
        struct Frame: @unchecked Sendable {
            let content: LiveCapturedPicture
            let metadata: LiveFrameMetadata
            let timing: LiveFrameTiming
        }

        private let profile: LiveCaptureProfile
        private let onFrame: @Sendable (Frame) -> Void
        private let onStop: @Sendable (String?) -> Void
        private let queue = DispatchQueue(label: "com.pmdroid.linui.live-window", qos: .userInitiated)
        private lazy var context = CIContext(options: [.cacheIntermediates: false])
        private var scStream: SCStream?
        private var framesPerSecond = LiveWindowsSettings.framesPerSecond
        /// The window in points and its backing scale, which cap the
        /// capture size when the profile asks for native resolution.
        private var windowSize = CGSize.zero
        private var pointPixelScale = 0.0

        init(
            profile: LiveCaptureProfile,
            onFrame: @escaping @Sendable (Frame) -> Void,
            onStop: @escaping @Sendable (String?) -> Void
        ) {
            self.profile = profile
            self.onFrame = onFrame
            self.onStop = onStop
            super.init()
        }

        /// The running apps and their windows, minimized ones included.
        static func listContent() async throws -> LiveWindowContent {
            let content = try await SCShareableContent.excludingDesktopWindows(
                true,
                onScreenWindowsOnly: false
            )
            let apps = content.applications.map { app in
                LiveRunningApp(
                    pid: app.processID,
                    bundleID: app.bundleIdentifier.isEmpty ? nil : app.bundleIdentifier,
                    name: app.applicationName,
                    isRegular: false
                )
            }
            let windows = content.windows.compactMap { window -> LiveWindowInfo? in
                guard let owner = window.owningApplication else {
                    return nil
                }
                return LiveWindowInfo(
                    id: window.windowID,
                    pid: owner.processID,
                    title: window.title ?? "",
                    isOnScreen: window.isOnScreen,
                    width: Double(window.frame.width),
                    height: Double(window.frame.height),
                    layer: window.windowLayer,
                    // Top-left origin, the space CGEvent locations use.
                    originX: Double(window.frame.minX),
                    originY: Double(window.frame.minY)
                )
            }
            return LiveWindowContent(apps: apps, windows: windows)
        }

        func start(_ request: LiveStreamRequest) async throws {
            let content = try await SCShareableContent.excludingDesktopWindows(
                true,
                onScreenWindowsOnly: false
            )
            guard let window = content.windows.first(where: {
                $0.windowID == request.windowID && $0.owningApplication?.processID == request.pid
            }) else {
                throw LiveCaptureError.windowGone
            }
            framesPerSecond = request.framesPerSecond
            let filter = SCContentFilter(desktopIndependentWindow: window)
            windowSize = window.frame.size
            pointPixelScale = Double(filter.pointPixelScale)
            let configuration = makeConfiguration(request.size, framesPerSecond: framesPerSecond)
            let newStream = SCStream(filter: filter, configuration: configuration, delegate: self)
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await newStream.startCapture()
            scStream = newStream
        }

        func resize(_ size: LivePixelSize, framesPerSecond: Int) async {
            guard let running = scStream else {
                return
            }
            self.framesPerSecond = framesPerSecond
            let configuration = makeConfiguration(size, framesPerSecond: framesPerSecond)
            try? await running.updateConfiguration(configuration)
        }

        /// Stops capturing and releases the stream.
        func stop() async {
            guard let running = scStream else {
                return
            }
            scStream = nil
            try? running.removeStreamOutput(self, type: .screen)
            try? await running.stopCapture()
        }

        /// View-sized, throttled, no cursor, no audio. The window is scaled
        /// to fit keeping its aspect ratio, so after it is resized it sits
        /// letterboxed in the frame until the next resize, and
        /// `LiveStreamGeometry` lines the picture up with it.
        ///
        /// With the standard profile the window is sampled at its full
        /// Retina resolution (`.best`) and scaled down on the GPU, but never
        /// captured larger than its own pixels; sRGB matches the Metal layer.
        private func makeConfiguration(
            _ requested: LivePixelSize,
            framesPerSecond: Int
        ) -> SCStreamConfiguration {
            let configuration = SCStreamConfiguration()
            var size = requested
            if profile.nativeResolution {
                size = requested.clamped(
                    toWindowWidth: Double(windowSize.width),
                    height: Double(windowSize.height),
                    pointPixelScale: pointPixelScale
                )
                configuration.captureResolution = .best
            }
            if profile.gpuFrames {
                configuration.colorSpaceName = CGColorSpace.sRGB
            }
            configuration.width = size.width
            configuration.height = size.height
            configuration.scalesToFit = true
            configuration.preservesAspectRatio = true
            configuration.minimumFrameInterval = CMTime(
                value: 1,
                timescale: CMTimeScale(max(framesPerSecond, 1))
            )
            configuration.queueDepth = profile.queueDepth
            configuration.showsCursor = false
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            return configuration
        }

        // MARK: SCStreamOutput

        func stream(
            _: SCStream,
            didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
            of type: SCStreamOutputType
        ) {
            let started = DispatchTime.now().uptimeNanoseconds
            let info = Self.frameInfo(sampleBuffer)
            guard type == .screen, sampleBuffer.isValid, Self.isComplete(info),
                  let pixelBuffer = sampleBuffer.imageBuffer
            else {
                return
            }
            let content: LiveCapturedPicture
            if profile.gpuFrames {
                content = .buffer(LiveFrameBuffer(pixelBuffer))
            } else {
                let image = CIImage(cvPixelBuffer: pixelBuffer)
                guard let cgImage = context.createCGImage(image, from: image.extent) else {
                    return
                }
                content = .image(cgImage)
            }
            let presented = sampleBuffer.presentationTimeStamp
            let timing = LiveFrameTiming(
                presentedAt: presented.isValid ? presented.seconds : nil,
                handlerSeconds: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
            )
            onFrame(Frame(content: content, metadata: Self.metadata(info), timing: timing))
        }

        private static func frameInfo(_ sampleBuffer: CMSampleBuffer) -> [SCStreamFrameInfo: Any]? {
            let attachments = CMSampleBufferGetSampleAttachmentsArray(
                sampleBuffer,
                createIfNecessary: false
            ) as? [[SCStreamFrameInfo: Any]]
            return attachments?.first
        }

        /// Only complete frames carry a new picture; idle frames repeat the last one.
        private static func isComplete(_ info: [SCStreamFrameInfo: Any]?) -> Bool {
            guard let rawStatus = info?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: rawStatus)
            else {
                return false
            }
            return status == .complete
        }

        /// The frame's content rectangle and scales. `contentRect` is a
        /// CGRect dictionary; the scales are CGFloat numbers.
        private static func metadata(_ info: [SCStreamFrameInfo: Any]?) -> LiveFrameMetadata {
            let rect = (info?[.contentRect] as? NSDictionary).flatMap {
                CGRect(dictionaryRepresentation: $0 as CFDictionary)
            }
            return LiveFrameMetadata(
                contentRect: rect,
                scaleFactor: (info?[.scaleFactor] as? NSNumber)?.doubleValue,
                contentScale: (info?[.contentScale] as? NSNumber)?.doubleValue
            )
        }

        // MARK: SCStreamDelegate

        /// The window closed, its app quit, or Screen Recording was turned off.
        func stream(_: SCStream, didStopWithError error: any Error) {
            scStream = nil
            onStop(error.localizedDescription)
        }
    }
#endif
