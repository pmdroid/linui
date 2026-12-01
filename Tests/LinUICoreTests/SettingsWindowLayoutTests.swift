import LinUICore
import Testing

/// The Settings window's height (PAS-3081): one height for every tab,
/// within the screen's visible frame.
struct SettingsWindowLayoutTests {
    /// A 13" MacBook Air at 1280 × 800 and 1440 × 900, less the menu bar and
    /// a bottom Dock.
    @Test(arguments: [800.0 - 25 - 70, 900.0 - 25 - 70])
    func neverTallerThanTheVisibleScreen(visibleHeight: Double) {
        let layout = SettingsWindowLayout(visibleHeight: visibleHeight, chromeHeight: 80)
        #expect(layout.maxHeight == visibleHeight - 80)
        #expect(layout.height(stored: 5000) == visibleHeight - 80)
        #expect(layout.height(stored: SettingsWindowLayout.defaultHeight) <= visibleHeight - 80)
    }

    @Test
    func opensAtTheStoredHeight() {
        let layout = SettingsWindowLayout(visibleHeight: 1000, chromeHeight: 80)
        #expect(layout.height(stored: 480) == 480)
        #expect(layout.height(stored: 0) == SettingsWindowLayout.defaultHeight)
        #expect(layout.height(stored: .nan) == SettingsWindowLayout.defaultHeight)
        #expect(layout.height(stored: 100) == SettingsWindowLayout.minHeight)
    }

    /// A screen too short for the minimum still gets a usable window.
    @Test
    func keepsTheMinimumOnATinyScreen() {
        let layout = SettingsWindowLayout(visibleHeight: 300, chromeHeight: 80)
        #expect(layout.maxHeight == SettingsWindowLayout.minHeight)
        #expect(layout.height(stored: 600) == SettingsWindowLayout.minHeight)
    }

    @Test
    func clampMovesATallWindowOntoTheScreen() {
        // Visible frame y 70...845; the window hangs off the bottom.
        let clamped = SettingsWindowLayout.clamp(
            frameMinY: -200,
            frameHeight: 1100,
            visibleMinY: 70,
            visibleHeight: 775
        )
        #expect(clamped.height == 775)
        #expect(clamped.minY == 70)

        let fits = SettingsWindowLayout.clamp(
            frameMinY: 200,
            frameHeight: 500,
            visibleMinY: 70,
            visibleHeight: 775
        )
        #expect(fits.minY == 200)
        #expect(fits.height == 500)

        // Too high: its top would sit under the menu bar.
        let high = SettingsWindowLayout.clamp(
            frameMinY: 500,
            frameHeight: 500,
            visibleMinY: 70,
            visibleHeight: 775
        )
        #expect(high.minY == 345)
    }
}
