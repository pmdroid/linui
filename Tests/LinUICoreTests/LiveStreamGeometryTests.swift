#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation
import LinUICore
import Testing

/// Where a click in a live picture lands in the source window: window frame,
/// the letterbox, zoom and Retina scale, without ScreenCaptureKit.
struct LiveStreamGeometryTests {
    private let window = CGSize(width: 1200, height: 800)

    private func close(_ lhs: CGPoint?, _ rhs: CGPoint, within tolerance: Double = 0.001) -> Bool {
        guard let lhs else {
            return false
        }
        return abs(lhs.x - rhs.x) <= tolerance && abs(lhs.y - rhs.y) <= tolerance
    }

    @Test
    func fitLetterboxesAndMapsThroughTheFittedRect() {
        // A 3:2 window in a tall tile: bars above and below.
        let geometry = LiveStreamGeometry(viewSize: CGSize(width: 360, height: 400), windowSize: window)
        #expect(abs(geometry.scale - 0.3) < 0.0001)
        #expect(geometry.contentRect == CGRect(x: 0, y: 80, width: 360, height: 240))
        #expect(close(geometry.windowPoint(at: CGPoint(x: 180, y: 200)), CGPoint(x: 600, y: 400)))
        #expect(close(geometry.windowPoint(at: CGPoint(x: 0, y: 80)), .zero))
        #expect(close(geometry.windowPoint(at: CGPoint(x: 360, y: 320)), CGPoint(x: 1200, y: 800)))
        // In the bars: not on the window.
        #expect(geometry.windowPoint(at: CGPoint(x: 180, y: 40)) == nil)
        #expect(geometry.windowPoint(at: CGPoint(x: 180, y: 360)) == nil)
        // A drag that leaves the picture stays on the window's edge.
        #expect(close(geometry.clampedWindowPoint(at: CGPoint(x: -20, y: 390)), CGPoint(x: 0, y: 800)))
    }

    @Test
    func fitLetterboxesSidewaysInAWideTile() {
        let geometry = LiveStreamGeometry(viewSize: CGSize(width: 600, height: 200), windowSize: window)
        #expect(abs(geometry.scale - 0.25) < 0.0001)
        #expect(geometry.contentRect == CGRect(x: 150, y: 0, width: 300, height: 200))
        #expect(close(geometry.windowPoint(at: CGPoint(x: 150 + 75, y: 50)), CGPoint(x: 300, y: 200)))
        #expect(geometry.windowPoint(at: CGPoint(x: 100, y: 50)) == nil)
    }

    @Test
    func retinaScaleOfTheStreamDoesNotMoveTheClick() throws {
        let view = CGSize(width: 360, height: 400)
        let point = CGPoint(x: 90, y: 140)
        let oneX = LiveStreamGeometry(
            viewSize: view,
            windowSize: window,
            imageSize: CGSize(width: 1200, height: 800)
        )
        let twoX = LiveStreamGeometry(
            viewSize: view,
            windowSize: window,
            imageSize: CGSize(width: 2400, height: 1600)
        )
        let panelSized = LiveStreamGeometry(
            viewSize: view,
            windowSize: window,
            imageSize: CGSize(width: 720, height: 480)
        )
        let expected = CGPoint(x: 300, y: 200)
        let bounds = CGRect(origin: CGPoint(x: -1440, y: 120), size: window)
        let display = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        for geometry in [oneX, twoX] {
            let windowPoint = try #require(geometry.windowPoint(at: point))
            #expect(close(windowPoint, expected))
            #expect(close(
                LiveStreamGeometry.pointerLocation(
                    windowPoint, onScreenWindowBounds: bounds, displayBounds: [display]
                ),
                CGPoint(x: -1140, y: 320)
            ))
        }
        #expect(close(panelSized.windowPoint(at: point), expected))
        // The frame is drawn exactly over the window's content.
        #expect(twoX.imageRect == twoX.contentRect)
    }

    @Test
    func aStreamLetterboxedByScreenCaptureKitIsDrawnSoTheWindowLinesUp() {
        // The window got narrower (1000 × 800) since the stream was set up
        // at 1200 × 800: the frame has 100 px bars left and right.
        let geometry = LiveStreamGeometry(
            viewSize: CGSize(width: 500, height: 400),
            windowSize: CGSize(width: 1000, height: 800),
            imageSize: CGSize(width: 1200, height: 800)
        )
        #expect(geometry.contentRect == CGRect(x: 0, y: 0, width: 500, height: 400))
        #expect(geometry.imageRect == CGRect(x: -50, y: 0, width: 600, height: 400))
        #expect(close(geometry.windowPoint(at: CGPoint(x: 250, y: 200)), CGPoint(x: 500, y: 400)))
    }

    @Test
    func actualSizeIsOnePointPerPointAndPans() {
        var geometry = LiveStreamGeometry(
            viewSize: CGSize(width: 360, height: 240),
            windowSize: window,
            zoom: .actualSize
        )
        #expect(geometry.scale == 1)
        #expect(close(geometry.windowPoint(at: CGPoint(x: 100, y: 50)), CGPoint(x: 100, y: 50)))
        geometry.pan = CGPoint(x: 300, y: 200)
        #expect(close(geometry.windowPoint(at: CGPoint(x: 100, y: 50)), CGPoint(x: 400, y: 250)))
        #expect(close(geometry.viewPoint(at: CGPoint(x: 400, y: 250)), CGPoint(x: 100, y: 50)))
        geometry.pan = CGPoint(x: 5000, y: -10)
        #expect(geometry.clampedPan == CGPoint(x: 840, y: 0))
        #expect(close(geometry.windowPoint(at: CGPoint(x: 360, y: 240)), CGPoint(x: 1200, y: 240)))
    }

    @Test
    func aSmallWindowAtActualSizeIsCentered() {
        let geometry = LiveStreamGeometry(
            viewSize: CGSize(width: 360, height: 240),
            windowSize: CGSize(width: 200, height: 100),
            zoom: .actualSize
        )
        #expect(geometry.contentRect == CGRect(x: 80, y: 70, width: 200, height: 100))
        #expect(close(geometry.windowPoint(at: CGPoint(x: 80, y: 70)), .zero))
        #expect(geometry.windowPoint(at: CGPoint(x: 10, y: 10)) == nil)
        #expect(geometry.maximumPan == .zero)
    }

    @Test
    func zoomingKeepsThePointUnderTheAnchor() {
        let fit = LiveStreamGeometry(viewSize: CGSize(width: 360, height: 400), windowSize: window)
        let anchor = CGPoint(x: 120, y: 150)
        let before = fit.windowPoint(at: anchor)
        let zoomed = fit.zoomed(to: .scale(2), anchor: anchor)
        #expect(zoomed.scale == 2)
        #expect(close(zoomed.windowPoint(at: anchor), before ?? .zero, within: 0.01))

        let pinched = zoomed.zoomed(by: 1.5, anchor: CGPoint(x: 300, y: 50))
        #expect(pinched.scale == 3)
        #expect(close(
            pinched.windowPoint(at: CGPoint(x: 300, y: 50)),
            zoomed.windowPoint(at: CGPoint(x: 300, y: 50)) ?? .zero,
            within: 0.01
        ))
        // Back to Fit: no pan left.
        #expect(pinched.zoomed(to: .fit).pan == .zero)
    }

    @Test
    func zoomStepsStartFromFitAndAreClamped() {
        let fit = LiveStreamGeometry(viewSize: CGSize(width: 360, height: 400), windowSize: window)
        let plus = fit.zoomed(by: LiveZoom.step)
        #expect(abs(plus.scale - 0.375) < 0.0001)
        #expect(fit.zoomed(by: 100).scale == LiveZoom.maximumScale)
        #expect(fit.zoomed(by: 0.001).scale == LiveZoom.minimumScale)
    }

    @Test
    func panningOnlyMovesAPictureLargerThanTheView() {
        let fit = LiveStreamGeometry(viewSize: CGSize(width: 360, height: 400), windowSize: window)
        #expect(fit.panned(byX: 50, y: 50).clampedPan == .zero)
        let actual = fit.zoomed(to: .actualSize).panned(byX: -10000, y: 30)
        #expect(actual.clampedPan.x == 0)
    }

    @Test(arguments: [
        CGRect(x: 0, y: 0, width: 1600, height: 1000),
        CGRect(x: -1440, y: 100, width: 1440, height: 900),
        CGRect(x: 0, y: 1000, width: 1440, height: 900),
        CGRect(x: 0, y: -900, width: 1440, height: 900),
    ])
    func pointerNearWindowTopUsesMainDisplayHeight(appKitDisplay: CGRect) {
        let display = LiveStreamGeometry.flipped(appKitDisplay, mainDisplayHeight: 1000)
        let bounds = CGRect(x: display.minX + 40, y: display.minY + 10, width: 300, height: 200)
        let location = LiveStreamGeometry.pointerLocation(
            CGPoint(x: 10, y: 5), onScreenWindowBounds: bounds, displayBounds: [display]
        )
        #expect(location == CGPoint(x: appKitDisplay.minX + 50, y: 1000 - appKitDisplay.maxY + 15))
    }

    @Test
    func pointerRequiresAnOnScreenWindowAndVisiblePoint() {
        let display = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let partial = CGRect(x: -100, y: 50, width: 300, height: 200)
        let offScreen = CGRect(x: -500, y: 50, width: 300, height: 200)

        func location(_ offset: CGFloat, in bounds: CGRect?) -> CGPoint? {
            LiveStreamGeometry.pointerLocation(
                CGPoint(x: offset, y: 20), onScreenWindowBounds: bounds, displayBounds: [display]
            )
        }

        #expect(location(110, in: partial) == CGPoint(x: 10, y: 70))
        #expect(location(110, in: nil) == nil)
        #expect(location(110, in: offScreen) == nil)
        #expect(location(50, in: partial) == nil)
        #expect(location(310, in: partial) == nil)
    }

    @Test
    func appKitAndCoreGraphicsSpacesFlipAroundTheMainDisplay() {
        let appKit = CGRect(x: 40, y: 100, width: 300, height: 200)
        let coreGraphics = LiveStreamGeometry.flipped(appKit, mainDisplayHeight: 1000)
        #expect(coreGraphics == CGRect(x: 40, y: 700, width: 300, height: 200))
        #expect(LiveStreamGeometry.flipped(coreGraphics, mainDisplayHeight: 1000) == appKit)
    }

    @Test
    func streamResolutionFollowsViewAndZoom() {
        func pixels(_ zoom: LiveZoom, scale: Double = 2) -> LivePixelSize {
            let box = LiveStreamGeometry.captureBox(
                windowWidth: 1200,
                windowHeight: 800,
                viewWidth: 360,
                viewHeight: 400,
                zoom: zoom
            )
            return LivePixelSize.fitting(
                windowWidth: 1200,
                windowHeight: 800,
                boxWidth: box.width,
                boxHeight: box.height,
                scale: scale
            )
        }
        #expect(pixels(.fit) == LivePixelSize(width: 720, height: 480))
        #expect(pixels(.scale(0.5)) == LivePixelSize(width: 1200, height: 800))
        #expect(pixels(.actualSize) == LivePixelSize(width: 2400, height: 1600))
        #expect(pixels(.actualSize, scale: 1) == LivePixelSize(width: 1200, height: 800))
        // Past 100 % the window's own pixels are enough.
        #expect(pixels(.scale(3)) == LivePixelSize(width: 2400, height: 1600))
    }
}
