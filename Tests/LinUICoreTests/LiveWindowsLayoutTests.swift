import Foundation
import LinUICore
import Testing

/// On the main actor like the controller tests, so their UserDefaults
/// suites aren't written from several threads at once (corelibs on Linux).
@MainActor
struct LiveWindowsLayoutTests {
    @Test
    func tilesShareTheHeightByWeight() {
        #expect(LiveTileSplit.heights(weights: [1, 1], total: 600) == [300, 300])
        #expect(LiveTileSplit.heights(weights: [2, 1], total: 600) == [400, 200])
        #expect(LiveTileSplit.heights(weights: [1, -3, .nan], total: 300) == [100, 100, 100])
        #expect(LiveTileSplit.heights(weights: [], total: 300).isEmpty)
    }

    @Test
    func draggingASplitterMovesHeightBetweenNeighbours() {
        let weights = LiveTileSplit.dragged(startHeights: [300, 300, 200], splitterBelow: 0, by: 100)
        let heights = LiveTileSplit.heights(weights: weights, total: 800)
        #expect(heights.map { $0.rounded() } == [400, 200, 200])
        #expect(abs(weights.reduce(0, +) - 3) < 0.0001)
    }

    @Test
    func aDraggedTileKeepsItsMinimumHeight() {
        let weights = LiveTileSplit.dragged(startHeights: [300, 300], splitterBelow: 0, by: 1000, minimum: 80)
        #expect(LiveTileSplit.heights(weights: weights, total: 600).map { $0.rounded() } == [520, 80])
        let up = LiveTileSplit.dragged(startHeights: [300, 300], splitterBelow: 0, by: -1000, minimum: 80)
        #expect(LiveTileSplit.heights(weights: up, total: 600).map { $0.rounded() } == [80, 520])
        // No splitter below the last tile.
        #expect(LiveTileSplit.dragged(startHeights: [300, 300], splitterBelow: 1, by: 50) == [1, 1])
    }

    @Test
    func panelWidthAndOpacityAreClamped() {
        #expect(LiveWindowsLayout(panelWidth: 10).panelWidth == LiveWindowsLayout.minimumPanelWidth)
        #expect(LiveWindowsLayout(panelWidth: 9000).panelWidth == LiveWindowsLayout.maximumPanelWidth)
        #expect(LiveWindowsLayout.clampedOpacity(0) == LiveWindowsLayout.minimumOverlayOpacity)
        #expect(LiveWindowsLayout.clampedOpacity(2) == 1)
    }

    @Test
    func layoutRoundTripsThroughUserDefaults() throws {
        let name = "LiveWindowsLayoutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let settings = LiveWindowsSettings(defaults: defaults)
        #expect(settings.layout == LiveWindowsLayout())

        let layout = LiveWindowsLayout(
            panelWidth: 520,
            tileWeights: ["chrome": 1.4, "grok-bot": 0.6],
            zooms: ["chrome": .actualSize, "grok-bot": .scale(0.8)],
            hidden: ["other"],
            collapsed: ["grok-bot"],
            poppedOut: ["grok-bot"],
            overlayOpacity: ["grok-bot": 0.9]
        )
        settings.layout = layout
        #expect(LiveWindowsSettings(defaults: defaults).layout == layout)
    }

    @Test
    func aLayoutWithMissingKeysStillLoads() throws {
        let data = Data(#"{"panelWidth": 480, "hidden": ["chrome"]}"#.utf8)
        let layout = try JSONDecoder().decode(LiveWindowsLayout.self, from: data)
        #expect(layout.panelWidth == 480)
        #expect(layout.hidden == ["chrome"])
        #expect(layout.zoom(for: "chrome") == .fit)
        #expect(layout.opacity(for: "chrome") == 1)
    }
}
