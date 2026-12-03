import Foundation
import LinUICore
import Testing

/// PAS-3223: the Metal frame path and its capture settings, with the old
/// capture kept behind diagnostics for before/after measurements.
@MainActor
struct LiveCaptureProfileTests {
    @Test
    func legacyCaptureAppliesOnlyWhileDiagnosticsAreOn() throws {
        let defaults = try #require(UserDefaults(suiteName: "LiveCaptureProfileTests.\(UUID())"))
        #expect(LiveCaptureProfile.current(in: defaults) == .standard)
        defaults.set(true, forKey: LiveInputTuning.Option.legacyCapture.defaultsKey)
        #expect(LiveCaptureProfile.current(in: defaults) == .standard)
        defaults.set(true, forKey: LiveInputTrace.showDiagnosticsKey)
        #expect(LiveCaptureProfile.current(in: defaults) == .legacy)
        #expect(LiveWindowsSettings(defaults: defaults).captureProfile.name == "legacy-cpu")
    }

    @Test
    func profilesSplitIdleAndInteractiveRates() {
        #expect(LiveCaptureProfile.standard.gpuFrames)
        #expect(LiveCaptureProfile.standard.framesPerSecond(interacting: false) == 30)
        #expect(LiveCaptureProfile.standard.framesPerSecond(interacting: true) == 60)
        #expect(LiveCaptureProfile.standard.queueDepth > LiveCaptureProfile.legacy.queueDepth)
        #expect(LiveCaptureProfile.legacy.framesPerSecond(interacting: false) == 15)
        #expect(!LiveCaptureProfile.legacy.gpuFrames)
        #expect(LiveCaptureProfile.standard.name == "metal")
    }

    @Test
    func captureSizeNeverExceedsTheWindowsOwnPixels() {
        let size = LivePixelSize(width: 2000, height: 1000)
        // A 800 × 400 pt window on a 1× display has 800 × 400 pixels.
        #expect(size.clamped(toWindowWidth: 800, height: 400, pointPixelScale: 1)
            == LivePixelSize(width: 800, height: 400))
        // On a Retina display it has 1600 × 800.
        #expect(size.clamped(toWindowWidth: 800, height: 400, pointPixelScale: 2)
            == LivePixelSize(width: 1600, height: 800))
        // Smaller requests and unknown scales are left alone.
        #expect(size.clamped(toWindowWidth: 1200, height: 600, pointPixelScale: 2) == size)
        #expect(size.clamped(toWindowWidth: 800, height: 400, pointPixelScale: 0) == size)
    }

    @Test
    func statsMeasureRateAndAverages() {
        var stats = LiveFrameStats(path: "metal")
        for index in 0 ..< 31 {
            let now = 100 + Double(index) / 30
            stats.recordFrame(
                width: 640,
                height: 400,
                now: now,
                presentedAt: now - 0.01,
                handlerSeconds: 0.0005
            )
        }
        #expect(stats.frames == 31)
        #expect(abs(stats.framesPerSecond - 30) < 0.01)
        #expect(abs(stats.deliveryMilliseconds - 10) < 0.01)
        #expect(abs(stats.handlerMilliseconds - 0.5) < 0.001)
        stats.recordDraw(seconds: 0.002)
        #expect(stats.drawn == 1)
        #expect(stats.summary.hasPrefix("metal · 640×400 · 30.0 fps"))
        #expect(stats.summary.contains("(1/31 drawn)"))
        // A frame stamped after it arrived doesn't skew the delay.
        stats.recordFrame(width: 640, height: 400, now: 200, presentedAt: 300, handlerSeconds: 0)
        #expect(abs(stats.deliveryMilliseconds - 10) < 0.01)
    }
}
