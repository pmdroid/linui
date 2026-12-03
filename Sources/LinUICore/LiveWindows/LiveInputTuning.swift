import Foundation

/// Live-window input and geometry changes that wait on the PAS-3165 matrix.
///
/// Each one changes how a click is mapped or delivered, and none has been
/// measured on a Mac yet, so the production defaults stay as they were.
/// They only apply while Settings › Experimental › Show input diagnostics is
/// on, where the trace and the Live Input Diagnostics report record them, so
/// they can be tried and compared before one becomes a default.
public struct LiveInputTuning: Equatable, Sendable {
    public enum Option: String, CaseIterable, Sendable {
        /// Line the picture up with ScreenCaptureKit's per-frame content
        /// rectangle (`SCStreamFrameInfo.contentRect`) instead of assuming
        /// the window is centered in the frame.
        case frameContentRect
        /// Map clicks with the window's listed bounds when it is missing from
        /// the on-screen list (another Space, minimized, or not yet listed),
        /// instead of dropping them as `target-not-on-screen`.
        case listedBounds
        /// Post SkyLight events even when the focus-without-raise record
        /// fails, instead of skipping the tier.
        case skyLightWithoutFocus
        /// Build forwarded events from a `.hidSystemState` event source, as
        /// in the spec's sketch, instead of no source.
        case hidSystemSource
        /// Let Chromium-family apps use the window-number `postToPid` tier
        /// instead of skipping it as `chromium-pointer-unsupported`.
        case chromiumWindowPID
        /// Capture as before PAS-3223 (`LiveCaptureProfile.legacy`): CPU
        /// `CGImage` frames, 15/60 fps, queue depth 3, automatic
        /// resolution. For measuring before against after; streams pick it
        /// up when they start, so press Try Again or reopen the tile.
        case legacyCapture

        public var defaultsKey: String {
            "experimental.liveWindows.tuning.\(rawValue)"
        }

        public var title: String {
            switch self {
            case .frameContentRect: "Use frame content rectangle"
            case .listedBounds: "Map clicks for windows not on screen"
            case .skyLightWithoutFocus: "Post SkyLight events without focus record"
            case .hidSystemSource: "HID system event source"
            case .chromiumWindowPID: "Window-number postToPid for Chromium"
            case .legacyCapture: "Capture as before PAS-3223 (CPU frames, 15 fps)"
            }
        }
    }

    public var enabled: Set<Option>

    public init(enabled: Set<Option> = []) {
        self.enabled = enabled
    }

    /// The options switched on, or none while input diagnostics are off.
    public static func current(in defaults: UserDefaults = .standard) -> LiveInputTuning {
        guard defaults.bool(forKey: LiveInputTrace.showDiagnosticsKey) else {
            return LiveInputTuning()
        }
        return LiveInputTuning(enabled: Set(Option.allCases.filter { defaults.bool(forKey: $0.defaultsKey) }))
    }

    public func isOn(_ option: Option) -> Bool {
        enabled.contains(option)
    }

    /// Sorted raw names, for traces and reports.
    public var names: [String] {
        enabled.map(\.rawValue).sorted()
    }
}
