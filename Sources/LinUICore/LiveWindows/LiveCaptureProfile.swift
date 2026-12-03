import Foundation

/// How a live window stream is captured and drawn (PAS-3223).
///
/// `standard` hands ScreenCaptureKit's IOSurface-backed pixel buffers
/// straight to a Metal view (no CPU copy), samples the window at its native
/// Retina resolution, and allows 30 frames per second while nobody
/// interacts. `legacy` is the capture as it was before: every frame turned
/// into a `CGImage` on the CPU, 15/60 frames per second, queue depth 3. It
/// is only used while Show input diagnostics and the `legacyCapture` tuning
/// option are both on, so the Live Input Diagnostics panel can measure
/// before against after on the same build.
public struct LiveCaptureProfile: Equatable, Sendable {
    /// Frames per second at most while nobody interacts with the picture.
    /// ScreenCaptureKit sends nothing while the window doesn't change, so
    /// this only costs while it animates.
    public var idleFramesPerSecond: Int
    /// Frames per second at most while clicks or keys keep coming.
    public var interactiveFramesPerSecond: Int
    /// `SCStreamConfiguration.queueDepth`: surfaces in the stream's pool.
    /// The Metal path keeps the latest one (and the GPU the one it draws),
    /// so it needs more than the minimum of 3 to never stall the stream.
    public var queueDepth: Int
    /// Capture at `SCCaptureResolutionType.best` and never ask for more
    /// pixels than the window has at its own backing scale.
    public var nativeResolution: Bool
    /// Hand the pixel buffer to the Metal view instead of a `CGImage`.
    public var gpuFrames: Bool

    public init(
        idleFramesPerSecond: Int,
        interactiveFramesPerSecond: Int,
        queueDepth: Int,
        nativeResolution: Bool,
        gpuFrames: Bool
    ) {
        self.idleFramesPerSecond = idleFramesPerSecond
        self.interactiveFramesPerSecond = interactiveFramesPerSecond
        self.queueDepth = queueDepth
        self.nativeResolution = nativeResolution
        self.gpuFrames = gpuFrames
    }

    public static let standard = LiveCaptureProfile(
        idleFramesPerSecond: LiveWindowsSettings.framesPerSecond,
        interactiveFramesPerSecond: LiveWindowsSettings.interactiveFramesPerSecond,
        queueDepth: 5,
        nativeResolution: true,
        gpuFrames: true
    )

    /// The capture before PAS-3223, for before/after measurements.
    public static let legacy = LiveCaptureProfile(
        idleFramesPerSecond: 15,
        interactiveFramesPerSecond: 60,
        queueDepth: 3,
        nativeResolution: false,
        gpuFrames: false
    )

    /// `legacy` while diagnostics and the `legacyCapture` option are on,
    /// `standard` otherwise.
    public static func current(in defaults: UserDefaults = .standard) -> LiveCaptureProfile {
        LiveInputTuning.current(in: defaults).isOn(.legacyCapture) ? .legacy : .standard
    }

    public func framesPerSecond(interacting: Bool) -> Int {
        interacting ? interactiveFramesPerSecond : idleFramesPerSecond
    }

    /// For traces and reports.
    public var name: String {
        self == .legacy ? "legacy-cpu" : (gpuFrames ? "metal" : "cpu")
    }
}

public extension LivePixelSize {
    /// No larger than the window's own pixels (`points × pointPixelScale`,
    /// ScreenCaptureKit's `SCContentFilter.pointPixelScale`): asking for
    /// more only upsamples. Keeps the aspect ratio; sides stay even.
    func clamped(
        toWindowWidth width: Double,
        height: Double,
        pointPixelScale scale: Double
    ) -> LivePixelSize {
        guard width > 0, height > 0, scale > 0 else {
            return self
        }
        let native = (width: width * scale, height: height * scale)
        let factor = min(native.width / Double(self.width), native.height / Double(self.height))
        guard factor < 1 else {
            return self
        }
        func even(_ value: Double) -> Int {
            max(2, Int(value.rounded()) & ~1)
        }
        return LivePixelSize(
            width: even(Double(self.width) * factor),
            height: even(Double(self.height) * factor)
        )
    }
}
