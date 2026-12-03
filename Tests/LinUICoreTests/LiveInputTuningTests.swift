#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation
import LinUICore
import Testing

/// PAS-3182: the unmeasured routing and geometry changes stay off by default
/// and only apply behind Show input diagnostics; undelivered clicks are named.
@MainActor
struct LiveInputTuningTests {
    @Test
    func tuningAppliesOnlyWhileDiagnosticsAreOn() throws {
        let defaults = try #require(UserDefaults(suiteName: "LiveInputTuningTests.\(UUID())"))
        #expect(LiveInputTuning.current(in: defaults).enabled.isEmpty)
        defaults.set(true, forKey: LiveInputTuning.Option.listedBounds.defaultsKey)
        defaults.set(true, forKey: LiveInputTuning.Option.hidSystemSource.defaultsKey)
        #expect(LiveInputTuning.current(in: defaults).enabled.isEmpty)
        defaults.set(true, forKey: LiveInputTrace.showDiagnosticsKey)
        let tuning = LiveInputTuning.current(in: defaults)
        #expect(tuning.isOn(.listedBounds))
        #expect(!tuning.isOn(.skyLightWithoutFocus))
        #expect(tuning.names == ["hidSystemSource", "listedBounds"])
    }

    @Test
    func offScreenWindowsAreDroppedUnlessListedBoundsAreAllowed() {
        let point = CGPoint(x: 10, y: 20)
        let listed = CGRect(x: 3000, y: 100, width: 800, height: 600)
        let displays = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        let dropped = LiveStreamGeometry.pointerPlacement(
            point, onScreenWindowBounds: nil, listedWindowBounds: listed,
            displayBounds: displays, allowListedBounds: false
        )
        #expect(dropped.point == nil)
        #expect(dropped.reason == "target-not-on-screen")
        let fallback = LiveStreamGeometry.pointerPlacement(
            point, onScreenWindowBounds: nil, listedWindowBounds: listed,
            displayBounds: displays, allowListedBounds: true
        )
        #expect(fallback.point == CGPoint(x: 3010, y: 120))
        #expect(fallback.usedListedBounds)
        let onScreen = LiveStreamGeometry.pointerPlacement(
            CGPoint(x: 900, y: 20), onScreenWindowBounds: CGRect(x: 0, y: 0, width: 800, height: 600),
            listedWindowBounds: listed, displayBounds: displays, allowListedBounds: true
        )
        #expect(onScreen.point == nil)
        #expect(onScreen.reason == "point-outside-window")
        #expect(!onScreen.usedListedBounds)
    }

    @Test
    func frameContentRectAcceptsPixelsOrPointsTimesScale() {
        let image = CGSize(width: 1200, height: 800)
        let window = CGSize(width: 500, height: 400)
        // Pixels: a 1000 × 800 window letterboxed 200 px from the left, not centered.
        let pixels = LiveStreamGeometry.frameContentRect(
            contentRect: CGRect(x: 200, y: 0, width: 1000, height: 800),
            scaleFactor: 2, imageSize: image, windowSize: window
        )
        #expect(pixels == CGRect(x: 200, y: 0, width: 1000, height: 800))
        // Points: the same rect reported at half size on a 2× display.
        let points = LiveStreamGeometry.frameContentRect(
            contentRect: CGRect(x: 100, y: 0, width: 500, height: 400),
            scaleFactor: 2, imageSize: image, windowSize: window
        )
        #expect(points == CGRect(x: 200, y: 0, width: 1000, height: 800))
        // The wrong shape, or a rect that spans neither axis, is ignored.
        let wrongShape = LiveStreamGeometry.frameContentRect(
            contentRect: CGRect(x: 0, y: 0, width: 1200, height: 800),
            scaleFactor: 1, imageSize: image, windowSize: window
        )
        #expect(wrongShape == nil)
        let small = LiveStreamGeometry.frameContentRect(
            contentRect: CGRect(x: 0, y: 0, width: 250, height: 200),
            scaleFactor: 1, imageSize: image, windowSize: window
        )
        #expect(small == nil)
    }

    @Test
    func pictureFollowsTheReportedContentRect() {
        let centered = LiveStreamGeometry(
            viewSize: CGSize(width: 500, height: 400),
            windowSize: CGSize(width: 1000, height: 800),
            imageSize: CGSize(width: 1200, height: 800)
        )
        #expect(centered.imageRect == CGRect(x: -50, y: 0, width: 600, height: 400))
        var reported = centered
        reported.frameContentRect = CGRect(x: 200, y: 0, width: 1000, height: 800)
        #expect(reported.imageRect == CGRect(x: -100, y: 0, width: 600, height: 400))
        // Clicks map through the view either way.
        #expect(reported.windowPoint(at: CGPoint(x: 250, y: 200)) == CGPoint(x: 500, y: 400))
        reported.frameContentRect = CGRect(x: 900, y: 0, width: 1000, height: 800)
        #expect(reported.imageRect == centered.imageRect)
    }

    @Test
    func metadataSummaryNamesRectAndScales() {
        let metadata = LiveFrameMetadata(
            contentRect: CGRect(x: 0, y: 0, width: 10, height: 20), scaleFactor: 2, contentScale: 0.5
        )
        #expect(metadata.summary == "(0.0,0.0,10.0,20.0)@2.0x0.5")
        #expect(LiveFrameMetadata().summary == "—")
    }

    @Test
    func undeliveredClicksSayWhy() {
        #expect(LiveInputRouter.undeliveredMessage(.ok, skips: []) == nil)
        #expect(LiveInputRouter.undeliveredMessage(.skipped("tile-not-interacting"), skips: []) == nil)
        #expect(
            LiveInputRouter.undeliveredMessage(
                .skipped("no-eligible-tier"),
                skips: ["skylight:target-not-on-screen", "pid:target-not-on-screen"]
            ) == "Not delivered: the window isn't on screen"
        )
        #expect(
            LiveInputRouter.undeliveredMessage(
                .skipped("no-eligible-tier"),
                skips: ["skylight:focus-without-raise-failed", "hid:focus-switch-disabled"]
            ) == "Not delivered in the background · Allow brief focus switch in Settings"
        )
        #expect(LiveInputRouter.undeliveredMessage(.failed("event-creation"), skips: [])
            == "Not delivered (event-creation)")
    }

    @Test
    func traceKeepsTheLastUndeliveredClickPerTile() {
        let trace = LiveInputTrace()
        let context = LiveInputTrace.Context(tileID: "chrome", app: "Chrome", windowID: 7)
        let down = LiveInputEvent(kind: .mouseDown(.left), windowPoint: .zero)
        trace.record(down, context: context, result: .skipped("letterbox"))
        #expect(trace.undelivered["chrome"] == "Not delivered: outside the captured window")
        trace.record(.init(kind: .mouseMoved), context: context, result: .ok)
        #expect(trace.undelivered["chrome"] != nil)
        trace.record(down, context: context, result: .ok)
        #expect(trace.undelivered["chrome"] == nil)
        trace.record(down, context: context, result: .failed("event-creation"))
        trace.clearUndelivered(tileID: "chrome")
        #expect(trace.undelivered.isEmpty)
    }
}
