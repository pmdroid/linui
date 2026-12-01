#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation
import LinUICore
import Testing

/// Hidden, collapsed and popped-out tiles, zoom and the saved layout.
@MainActor
struct LiveWindowsLayoutControllerTests: LiveWindowsTestFixture {
    @Test
    func aPoppedOutOverlayKeepsCapturingWhileVisible() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        let controller = try await makeCapturing(backend, input: input)

        controller.popOut(tileID: grokID)
        await controller.settled()
        #expect(controller.overlayTileIDs == [grokID])
        // Until the overlay is on screen nothing captures it.
        #expect(!backend.running.contains(grokID))
        #expect(controller.tiles[1].status == .paused)

        controller.setOverlayVisible(true, tileID: grokID)
        await controller.settled()
        #expect(backend.running.contains(grokID))

        controller.setAppActive(false)
        controller.setPanelExpanded(false)
        await controller.settled()
        #expect(backend.running == [grokID])
        #expect(controller.tiles.map { $0.status } == [.paused, .live])

        // Covered, minimized or on another Space: paused like the panel.
        controller.setOverlayVisible(false, tileID: grokID)
        await controller.settled()
        #expect(backend.running.isEmpty)

        // Snapped back: the panel's rules again.
        controller.setOverlayVisible(true, tileID: grokID)
        controller.snapBack(tileID: grokID)
        await controller.settled()
        #expect(backend.running.isEmpty)
        controller.setPanelExpanded(true)
        controller.setAppActive(true)
        await controller.settled()
        #expect(backend.running == [chromeID, grokID])
        #expect(controller.overlayTileIDs.isEmpty)
    }

    @Test
    func hiddenAndCollapsedTilesStopAndTheLayoutIsRemembered() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        let settings = try makeSettings()
        let controller = try await makeCapturing(backend, input: input, settings: settings)

        controller.setHidden(true, tileID: chromeID)
        controller.setCollapsed(true, tileID: grokID)
        controller.setPanelWidth(520)
        controller.setTileWeights([chromeID: 1.5, grokID: 0.5])
        controller.setOverlayOpacity(0.9, tileID: grokID)
        await controller.settled()
        #expect(backend.running.isEmpty)
        #expect(controller.tiles.map { $0.status } == [.paused, .paused])

        let relaunched = try makeController(makeBackend(), input: FakeLiveInputBackend(), settings: settings)
        #expect(relaunched.isHidden(chromeID))
        #expect(relaunched.layout.collapsed == [grokID])
        #expect(relaunched.layout.panelWidth == 520)
        #expect(relaunched.layout.weight(for: chromeID) == 1.5)
        #expect(relaunched.layout.opacity(for: grokID) == 0.9)

        controller.setHidden(false, tileID: chromeID)
        controller.setCollapsed(false, tileID: grokID)
        await controller.settled()
        #expect(backend.running == [chromeID, grokID])
    }

    @Test
    func zoomIsRememberedAndDrivesTheStreamResolution() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        let settings = try makeSettings()
        let controller = try await makeCapturing(backend, input: input, settings: settings)
        controller.setTileSize(width: 300, height: 400, scale: 2, for: chromeID)
        await controller.settled()
        #expect(backend.resized.last == LivePixelSize(width: 600, height: 400))

        controller.setZoom(.actualSize, tileID: chromeID)
        await controller.settled()
        #expect(backend.resized.last == LivePixelSize(width: 2400, height: 1600))
        #expect(settings.layout.zoom(for: chromeID) == .actualSize)

        controller.zoomOut(tileID: chromeID)
        #expect(controller.layout.zoom(for: chromeID) == .scale(0.8))
        controller.pan(tileID: chromeID, byX: 10000, y: 10000)
        let pan = try #require(controller.pans[chromeID])
        #expect(pan == CGPoint(x: 660, y: 240))

        controller.setZoom(.fit, tileID: chromeID)
        #expect(controller.pans[chromeID] == nil)
        #expect(settings.layout.zooms[chromeID] == nil)
    }

    @Test
    func removingAnAppForgetsItsLayout() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        let settings = try makeSettings()
        let controller = try await makeCapturing(backend, input: input, settings: settings)
        controller.popOut(tileID: grokID)
        controller.setZoom(.actualSize, tileID: grokID)
        controller.removeWatchedApp(id: grokID)
        await controller.settled()
        #expect(!settings.layout.poppedOut.contains(grokID))
        #expect(settings.layout.zooms[grokID] == nil)
    }
}
