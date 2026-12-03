#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation
import LinUICore
import Testing

/// An input backend that records what the controller sends.
@MainActor
final class FakeLiveInputBackend: LiveInputBackend {
    var trusted = false
    var grantsOnRequest = false
    private(set) var checks = 0
    private(set) var requests = 0
    private(set) var events: [LiveInputEvent] = []
    private(set) var targets: [LiveInputTarget] = []
    private(set) var ended: [LiveInputTarget] = []

    var callCount: Int {
        checks + requests + events.count + ended.count
    }

    func accessibilityTrusted() -> Bool {
        checks += 1
        return trusted
    }

    func requestAccessibility() -> Bool {
        requests += 1
        trusted = grantsOnRequest
        return trusted
    }

    func post(_ event: LiveInputEvent, to target: LiveInputTarget) {
        events.append(event)
        targets.append(target)
    }

    func endDelivery(to target: LiveInputTarget) {
        ended.append(target)
    }
}

@MainActor
struct LiveWindowsInteractionTests: LiveWindowsTestFixture {
    @Test
    func pointerEventsUseHIDWhileKeysUseTheProcessQueue() {
        let pointerEvents: [LiveInputEvent.Kind] = [
            .mouseDown(.left), .mouseUp(.left), .mouseDragged(.left), .mouseMoved,
            .scroll(LiveScroll(deltaX: 0, deltaY: 3, isPrecise: false)),
            .scroll(LiveScroll(deltaX: 0, deltaY: 3, isPrecise: true)),
        ]
        let key = LiveKey(keyCode: 0, characters: "a")
        let keyboardEvents: [LiveInputEvent.Kind] = [.keyDown(key), .keyUp(key), .flagsChanged(keyCode: 56)]
        #expect(pointerEvents.allSatisfy { LiveInputEvent(kind: $0).isMouse })
        #expect(keyboardEvents.allSatisfy { !LiveInputEvent(kind: $0).isMouse })
    }

    // MARK: Permission

    @Test
    func nothingIsCheckedOrAskedWhileTheSwitchIsOff() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        let controller = try makeController(backend, input: input)
        controller.panelDidAppear()
        #expect(controller.beginInteraction(tileID: chromeID) == .viewOnly)
        controller.requestAccessibility()
        controller.showAccessibilityPrompt(tileID: chromeID)
        controller.checkInputPermission()
        controller.setAppActive(false)
        controller.setAppActive(true)
        #expect(!controller.send(.keyDown(LiveKey(keyCode: 0, characters: "a")), tileID: chromeID))
        controller.popOut(tileID: grokID)
        controller.setOverlayVisible(true, tileID: grokID)
        await controller.settled()
        #expect(input.callCount == 0)
        #expect(backend.callCount == 0)
        #expect(controller.inputPermission == .unknown)
        #expect(controller.accessibilityPromptTileID == nil)
        #expect(controller.overlayTileIDs.isEmpty)
    }

    @Test
    func watchingTheStreamNeverAsksForAccessibility() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        let controller = try await makeCapturing(backend, input: input)
        controller.setTileSize(width: 300, height: 200, scale: 2, for: chromeID)
        controller.setZoom(.actualSize, tileID: chromeID)
        controller.pan(tileID: chromeID, byX: 40, y: 40)
        controller.setAppActive(false)
        controller.setAppActive(true)
        await controller.settled()
        #expect(controller.tiles.map { $0.status } == [.live, .live])
        #expect(input.requests == 0)
        #expect(controller.accessibilityPromptTileID == nil)
    }

    @Test
    func theFirstClickExplainsAccessibilityBeforeAsking() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        let controller = try await makeCapturing(backend, input: input)

        #expect(controller.beginInteraction(tileID: chromeID) == .needsPermission)
        #expect(controller.accessibilityPromptTileID == chromeID)
        #expect(controller.inputPermission == .notRequested)
        #expect(input.requests == 0)
        #expect(backend.broughtToFront.isEmpty)

        controller.requestAccessibility()
        #expect(input.requests == 1)
        #expect(controller.inputPermission == .denied)
        #expect(controller.accessibilityPromptTileID == nil)

        // Denied: view-only, a click brings the app forward, no new prompt.
        #expect(controller.beginInteraction(tileID: chromeID) == .viewOnly)
        #expect(backend.broughtToFront == [10])
        #expect(input.requests == 1)
        #expect(!controller.send(
            .mouseDown(.left),
            at: CGPoint(x: 180, y: 200),
            in: tileGeometry,
            tileID: chromeID
        ))

        // Turned on in System Settings; LinUI becomes active again.
        input.trusted = true
        controller.setAppActive(false)
        controller.setAppActive(true)
        #expect(controller.inputPermission == .granted)
        #expect(controller.beginInteraction(tileID: chromeID) == .interacting)
        #expect(controller.interactingTileID == chromeID)
        #expect(input.requests == 1)
    }

    @Test
    func notNowLeavesThePictureViewOnly() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        let settings = try makeSettings()
        let controller = try await makeCapturing(backend, input: input, settings: settings)
        #expect(controller.beginInteraction(tileID: grokID) == .needsPermission)
        controller.dismissAccessibilityPrompt()
        #expect(controller.inputPermission == .denied)
        #expect(controller.beginInteraction(tileID: grokID) == .viewOnly)
        #expect(backend.broughtToFront == [20])
        #expect(input.requests == 0)
        // Its footer offers the explanation again.
        controller.showAccessibilityPrompt(tileID: grokID)
        #expect(controller.accessibilityPromptTileID == grokID)
    }

    // MARK: Delivery

    @Test
    func clicksScrollsAndKeysReachTheWindow() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        input.trusted = true
        let controller = try await makeCapturing(backend, input: input)
        #expect(controller.beginInteraction(tileID: chromeID) == .interacting)

        #expect(controller.send(
            .mouseDown(.left),
            at: CGPoint(x: 180, y: 200),
            in: tileGeometry,
            clickCount: 1,
            tileID: chromeID
        ))
        #expect(input.events.last?.windowPoint == CGPoint(x: 600, y: 400))
        #expect(input.events.last?.clickCount == 1)
        let target = try #require(input.targets.last)
        #expect(target.pid == 10)
        #expect(target.windowID == 1)
        #expect(target.frame == CGRect(x: 200, y: 90, width: 1200, height: 800))
        #expect(target.delivery == .background)

        // In the letterbox bar: dropped. A drag past the edge stays on it.
        #expect(!controller.send(
            .mouseDown(.left),
            at: CGPoint(x: 180, y: 20),
            in: tileGeometry,
            tileID: chromeID
        ))
        #expect(LiveInputTrace.shared.entries.last?.summary.contains("skipped:letterbox") == true)
        #expect(controller.send(
            .mouseDragged(.left),
            at: CGPoint(x: 400, y: 20),
            in: tileGeometry,
            tileID: chromeID
        ))
        #expect(input.events.last?.windowPoint == CGPoint(x: 1200, y: 0))

        // A trackpad scroll moves the window's content as far as the fingers.
        let scroll = LiveScroll(deltaX: 0, deltaY: 30, isPrecise: true)
        #expect(controller.send(
            .scroll(scroll),
            at: CGPoint(x: 180, y: 200),
            in: tileGeometry,
            tileID: chromeID
        ))
        guard case let .scroll(sent)? = input.events.last?.kind else {
            Issue.record("Expected a scroll")
            return
        }
        #expect(abs(sent.deltaY - 100) < 0.001)

        let key = LiveKey(keyCode: 0, characters: "a")
        #expect(controller.send(.keyDown(key), flags: 1 << 17, tileID: chromeID))
        #expect(input.events.last == LiveInputEvent(kind: .keyDown(key), flags: 1 << 17))
        // Mouse events need a point.
        #expect(!controller.send(.mouseMoved, tileID: chromeID))
        #expect(LiveInputTrace.shared.entries.last?.summary.contains("skipped:missing-geometry") == true)
    }

    @Test
    func escapeReleasesAndOnlyTheInteractingTileSends() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        input.trusted = true
        let controller = try await makeCapturing(backend, input: input)
        let key = LiveKey(keyCode: 0, characters: "a")
        #expect(!controller.send(.keyDown(key), tileID: chromeID))
        controller.beginInteraction(tileID: chromeID)
        #expect(!controller.send(.keyDown(key), tileID: grokID))

        controller.endInteraction(tileID: chromeID)
        #expect(controller.interactingTileID == nil)
        #expect(input.ended.map { $0.windowID } == [1])
        #expect(!controller.send(.keyDown(key), tileID: chromeID))
        #expect(input.events.isEmpty)
    }

    @Test
    func clickingAnotherPictureMovesInteractionThere() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        input.trusted = true
        let controller = try await makeCapturing(backend, input: input)
        controller.beginInteraction(tileID: chromeID)
        #expect(controller.beginInteraction(tileID: grokID) == .interacting)
        #expect(controller.interactingTileID == grokID)
        #expect(input.ended.map { $0.pid } == [10])
    }

    @Test
    func deactivatingLinUIEndsInteractionWithThePanelButNotAnOverlay() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        input.trusted = true
        let controller = try await makeCapturing(backend, input: input)
        controller.beginInteraction(tileID: chromeID)
        controller.setAppActive(false)
        #expect(controller.interactingTileID == nil)

        controller.setAppActive(true)
        controller.popOut(tileID: grokID)
        controller.setOverlayVisible(true, tileID: grokID)
        await controller.settled()
        #expect(controller.beginInteraction(tileID: grokID) == .interacting)
        controller.setAppActive(false)
        await controller.settled()
        #expect(controller.interactingTileID == grokID)
        #expect(controller.send(.keyDown(LiveKey(keyCode: 0, characters: "a")), tileID: grokID))
    }

    @Test
    func theRaiseFallbackStillReleasesInteractionOnAnOrdinaryAppSwitch() async throws {
        let backend = makeBackend()
        let input = FakeLiveInputBackend()
        input.trusted = true
        let controller = try await makeCapturing(backend, input: input)
        controller.setInputDelivery(.allowBriefFocusSwitch)
        controller.beginInteraction(tileID: chromeID)
        #expect(controller.send(
            .mouseDown(.left),
            at: CGPoint(x: 180, y: 200),
            in: tileGeometry,
            tileID: chromeID
        ))
        #expect(input.targets.last?.delivery == .allowBriefFocusSwitch)
        controller.setAppActive(false)
        #expect(controller.interactingTileID == nil)
    }

    // MARK: Frame rate

    @Test
    func frameRateRisesWhileInteractingAndDropsWhenIdle() async throws {
        let backend = makeBackend()
        let idle = LiveWindowsSettings.framesPerSecond
        let input = FakeLiveInputBackend()
        input.trusted = true
        let controller = try await makeCapturing(backend, input: input, idleDelay: .milliseconds(300))
        #expect(backend.rateHistory[chromeID] == [idle])

        controller.beginInteraction(tileID: chromeID)
        await controller.settled()
        #expect(backend.rateHistory[chromeID]?.dropFirst().first == 60)
        #expect(backend.rateHistory[grokID] == [idle])

        // No input for a while: back to the idle rate while still interacting.
        try await waitUntil { backend.rates[chromeID] == idle }
        await controller.settled()
        #expect(controller.interactingTileID == chromeID)

        let changes = backend.rateHistory[chromeID]?.count ?? 0
        controller.send(.keyDown(LiveKey(keyCode: 0, characters: "a")), tileID: chromeID)
        await controller.settled()
        #expect(backend.rateHistory[chromeID]?.dropFirst(changes).first == 60)
        controller.endInteraction(tileID: chromeID)
        await controller.settled()
        #expect(backend.rates[chromeID] == idle)
        // The rate changed on the running stream; no restart.
        #expect(backend.started.count == 2)
    }
}
