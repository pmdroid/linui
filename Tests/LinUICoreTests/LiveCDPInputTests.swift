import Foundation
import LinUICore
import Testing

struct LiveCDPInputTests {
    @Test
    func mapsWindowChromeAndPageZoomOnASecondaryDisplay() {
        let webArea = CGRect(x: -1300, y: 180, width: 1000, height: 750)
        let cssSize = CGSize(width: 800, height: 600)
        #expect(LiveCDPInput.viewportPoint(CGPoint(x: -800, y: 555), in: webArea, cssSize: cssSize)
            == CGPoint(x: 400, y: 300))
        #expect(LiveCDPInput.viewportPoint(CGPoint(x: -800, y: 150), in: webArea, cssSize: cssSize) == nil)
        #expect(LiveCDPInput.viewportPoint(
            CGPoint(x: -800, y: 555), in: webArea, cssSize: CGSize(width: 600, height: 600)
        ) == nil)
    }

    @Test
    func rightButtonAndWheelUseCDPInputConventions() throws {
        let down = LiveInputEvent(kind: .mouseDown(.right), clickCount: 2, flags: 1 << 20 | 1 << 17)
        let button = try #require(LiveCDPInput.mouseParameters(down, at: .zero, scale: 1))
        #expect(button["type"] as? String == "mousePressed")
        #expect(button["button"] as? String == "right")
        #expect(button["buttons"] as? Int == 2)
        #expect(button["clickCount"] as? Int == 2)
        #expect(button["modifiers"] as? UInt64 == 12)

        let up = LiveInputEvent(kind: .mouseUp(.right), clickCount: 2)
        let release = try #require(LiveCDPInput.mouseParameters(up, at: .zero, scale: 1))
        #expect(release["type"] as? String == "mouseReleased")
        #expect(release["buttons"] as? Int == 0)

        let scroll = LiveInputEvent(kind: .scroll(.init(deltaX: 2, deltaY: -10, isPrecise: true)))
        let wheel = try #require(LiveCDPInput.mouseParameters(scroll, at: .zero, scale: 0.8))
        #expect(wheel["type"] as? String == "mouseWheel")
        #expect(wheel["deltaX"] as? Double == -1.6)
        #expect(wheel["deltaY"] as? Double == 8)
    }
}
