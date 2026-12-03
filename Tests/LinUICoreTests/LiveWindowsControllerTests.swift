import Foundation
import LinUICore
import Testing

/// A capture backend that records what the controller asks of it.
@MainActor
final class FakeLiveWindowBackend: LiveWindowBackend {
    var allowed = true
    var grantsOnRequest = true
    var contentResult: Result<LiveWindowContent, any Error> = .success(LiveWindowContent(
        apps: [],
        windows: []
    ))
    var startError: (any Error)?

    private(set) var permissionChecks = 0
    private(set) var permissionRequests = 0
    private(set) var contentCalls = 0
    private(set) var started: [LiveStreamRequest] = []
    private(set) var resized: [LivePixelSize] = []
    /// The frame rate each tile's stream runs at, as last started or changed.
    private(set) var rates: [String: Int] = [:]
    /// Every rate each tile's stream started or changed to, in order.
    private(set) var rateHistory: [String: [Int]] = [:]
    private(set) var stopped: [String] = []
    private(set) var broughtToFront: [Int32] = []
    private var onStops: [String: @Sendable (String?) -> Void] = [:]

    /// Tile ids with a stream running.
    private(set) var running: Set<String> = []

    /// Every call, so "never touched" is one check.
    var callCount: Int {
        permissionChecks + permissionRequests + contentCalls + started.count + resized.count + stopped.count
            + broughtToFront.count
    }

    func screenRecordingAllowed() -> Bool {
        permissionChecks += 1
        return allowed
    }

    func requestScreenRecording() -> Bool {
        permissionRequests += 1
        allowed = grantsOnRequest
        return allowed
    }

    /// Answers for the next `content()` calls, in order; the last one stays.
    var upcomingContent: [LiveWindowContent] = []

    func content() async throws -> LiveWindowContent {
        contentCalls += 1
        if !upcomingContent.isEmpty {
            contentResult = .success(upcomingContent.removeFirst())
        }
        return try contentResult.get()
    }

    func startStream(
        _ request: LiveStreamRequest,
        onStop: @escaping @Sendable (String?) -> Void
    ) async throws {
        if let startError {
            throw startError
        }
        started.append(request)
        running.insert(request.tileID)
        rates[request.tileID] = request.framesPerSecond
        rateHistory[request.tileID, default: []].append(request.framesPerSecond)
        onStops[request.tileID] = onStop
    }

    func resizeStream(tileID: String, size: LivePixelSize, framesPerSecond: Int) async {
        resized.append(size)
        rates[tileID] = framesPerSecond
        rateHistory[tileID, default: []].append(framesPerSecond)
    }

    func stopStream(tileID: String) async {
        stopped.append(tileID)
        running.remove(tileID)
    }

    func bringToFront(pid: Int32, windowID _: UInt32?) {
        broughtToFront.append(pid)
    }

    /// The stream ends by itself, as when the window closes.
    func endStream(_ tileID: String, message: String) {
        running.remove(tileID)
        onStops[tileID]?(message)
    }
}

struct FakeCaptureError: LocalizedError {
    var errorDescription: String? {
        "Capture failed"
    }
}

@MainActor
struct LiveWindowsControllerTests {
    private let chrome = LiveRunningApp(
        pid: 10,
        bundleID: "com.google.Chrome",
        name: "Google Chrome",
        isRegular: true
    )
    private let grok = LiveRunningApp(
        pid: 20,
        bundleID: "ai.example.grokbot",
        name: "Grok Bot",
        isRegular: true
    )
    private let chromeWindow = LiveWindowInfo(
        id: 1,
        pid: 10,
        title: "PR #1287",
        isOnScreen: true,
        width: 1200,
        height: 800
    )
    private let grokWindow = LiveWindowInfo(
        id: 2,
        pid: 20,
        title: "Review",
        isOnScreen: true,
        width: 600,
        height: 900
    )

    private func makeSettings() throws -> LiveWindowsSettings {
        let name = "LiveWindowsControllerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return LiveWindowsSettings(defaults: defaults)
    }

    private func makeBackend() -> FakeLiveWindowBackend {
        let backend = FakeLiveWindowBackend()
        backend.contentResult = .success(LiveWindowContent(
            apps: [chrome, grok],
            windows: [chromeWindow, grokWindow]
        ))
        return backend
    }

    /// Armed, permission granted, panel on screen, LinUI active.
    private func makeCapturing(
        _ backend: FakeLiveWindowBackend,
        settings: LiveWindowsSettings? = nil
    ) async throws -> LiveWindowsController {
        let controller = try LiveWindowsController(
            backend: backend,
            settings: settings ?? makeSettings(),
            refreshInterval: nil
        )
        controller.setArmed(true)
        controller.panelDidAppear()
        await controller.settled()
        return controller
    }

    @Test
    func offByDefaultAndNeverTouchesCapture() async throws {
        let backend = makeBackend()
        let controller = try LiveWindowsController(
            backend: backend,
            settings: makeSettings(),
            refreshInterval: nil
        )
        #expect(controller.isArmed == false)
        #expect(controller.showsPanel == false)

        // Everything a window and the app do while the switch is off.
        controller.panelDidAppear()
        controller.setAppActive(false)
        controller.setAppActive(true)
        controller.setPanelExpanded(false)
        controller.setPanelExpanded(true)
        controller.retry()
        controller.requestPermission()
        controller.bringToFront(tileID: WatchedApp.chrome.id)
        await controller.settled()

        #expect(controller.isArmed == false)
        #expect(controller.shouldCapture == false)
        #expect(controller.permission == .unknown)
        #expect(backend.callCount == 0)
        #expect(controller.tiles.allSatisfy { $0.status == .paused })
    }

    @Test
    func armedOnlyOnceTheSwitchIsOn() throws {
        let settings = try makeSettings()
        let backend = makeBackend()
        #expect(LiveWindowsController(backend: backend, settings: settings, refreshInterval: nil)
            .isArmed == false)
        settings.isEnabled = true
        let relaunched = LiveWindowsController(backend: backend, settings: settings, refreshInterval: nil)
        #expect(relaunched.isArmed)
        #expect(relaunched.permission == .granted)
    }

    @Test
    func streamsChromeAndGrokBotAtTheIdleFrameRate() async throws {
        let backend = makeBackend()
        let controller = try await makeCapturing(backend)
        #expect(controller.shouldCapture)
        #expect(backend.permissionRequests == 0)
        #expect(backend.started.map { $0.windowID } == [1, 2])
        #expect(backend.started.allSatisfy { $0.framesPerSecond == LiveWindowsSettings.framesPerSecond })
        #expect(controller.tiles.map { $0.status } == [.live, .live])
        #expect(controller.tiles.map { $0.runningApp?.pid } == [10, 20])
    }

    @Test
    func turningTheSwitchOffStopsEveryStream() async throws {
        let backend = makeBackend()
        let controller = try await makeCapturing(backend)
        controller.setArmed(false)
        await controller.settled()
        #expect(backend.running.isEmpty)
        #expect(Set(backend.stopped) == [WatchedApp.chrome.id, WatchedApp.grokBot.id])
        #expect(controller.permission == .unknown)
        #expect(controller.tiles.allSatisfy { $0.status == .paused })
    }

    @Test
    func pausesWhileCollapsedHiddenOrInactiveAndResumes() async throws {
        let backend = makeBackend()
        let controller = try await makeCapturing(backend)

        controller.setPanelExpanded(false)
        await controller.settled()
        #expect(backend.running.isEmpty)
        controller.setPanelExpanded(true)
        await controller.settled()
        #expect(backend.running.count == 2)

        controller.setAppActive(false)
        await controller.settled()
        #expect(backend.running.isEmpty)
        #expect(controller.tiles.allSatisfy { $0.status == .paused })
        controller.setAppActive(true)
        await controller.settled()
        #expect(backend.running.count == 2)

        controller.panelDidDisappear()
        await controller.settled()
        #expect(backend.running.isEmpty)
        #expect(backend.started.count == 6)
    }

    @Test
    func permissionIsAskedOnlyWhenTheUserAsks() async throws {
        let backend = makeBackend()
        backend.allowed = false
        let controller = try await makeCapturing(backend)
        #expect(controller.permission == .notRequested)
        #expect(backend.permissionRequests == 0)
        #expect(backend.contentCalls == 0)

        backend.grantsOnRequest = false
        controller.requestPermission()
        await controller.settled()
        #expect(controller.permission == .denied)
        #expect(backend.contentCalls == 0)

        // Allowed in System Settings, then LinUI becomes active again.
        backend.allowed = true
        controller.setAppActive(false)
        controller.setAppActive(true)
        await controller.settled()
        #expect(controller.permission == .granted)
        #expect(backend.running.count == 2)
    }

    @Test
    func revokedPermissionStopsWithoutRetrying() async throws {
        let backend = makeBackend()
        let controller = try await makeCapturing(backend)
        backend.allowed = false
        backend.endStream(WatchedApp.chrome.id, message: "The user declined")
        try await waitUntil { controller.permission != .granted }
        await controller.settled()
        #expect(controller.permission == .notRequested)
        #expect(backend.running.isEmpty)
        let contentCalls = backend.contentCalls
        controller.update()
        await controller.settled()
        #expect(backend.contentCalls == contentCalls)
    }

    @Test
    func emptyStatesForMissingAppAndMinimizedOrClosedWindow() async throws {
        let backend = makeBackend()
        var minimized = grokWindow
        minimized.isOnScreen = false
        backend.contentResult = .success(LiveWindowContent(apps: [grok], windows: [minimized]))
        let controller = try await makeCapturing(backend)
        #expect(controller.tiles.map { $0.status } == [.appNotRunning, .windowMinimized])
        #expect(backend.started.isEmpty)

        backend.contentResult = .success(LiveWindowContent(apps: [grok], windows: []))
        controller.retry()
        await controller.settled()
        #expect(controller.tiles[1].status == .noWindow(pickClosed: false))
    }

    @Test
    func aClosedWindowStopsItsStreamAndShowsWhatIsLeft() async throws {
        let backend = makeBackend()
        let controller = try await makeCapturing(backend)
        backend.contentResult = .success(LiveWindowContent(apps: [chrome, grok], windows: [grokWindow]))
        backend.endStream(WatchedApp.chrome.id, message: "Window closed")
        try await waitUntil { controller.tiles[0].status == .noWindow(pickClosed: false) }
        #expect(controller.tiles[1].status == .live)
    }

    @Test
    func severalWindowsArePickedAndThePickIsRemembered() async throws {
        let backend = makeBackend()
        let settings = try makeSettings()
        let second = LiveWindowInfo(id: 5, pid: 10, title: "Docs", isOnScreen: true, width: 1000, height: 700)
        backend.contentResult = .success(LiveWindowContent(apps: [chrome], windows: [chromeWindow, second]))
        let controller = try await makeCapturing(backend, settings: settings)
        #expect(controller.tiles[0].status == .chooseWindow(pickClosed: false))
        #expect(controller.tiles[0].windowChoices.map { $0.id } == [5, 1])

        controller.pickWindow(chromeWindow, for: WatchedApp.chrome.id)
        await controller.settled()
        #expect(controller.tiles[0].status == .live)
        #expect(backend.started.last?.windowID == 1)
        #expect(settings.windowPicks[WatchedApp.chrome.id]?.windowID == 1)
    }

    @Test
    func failedStartIsNotRetriedUntilAsked() async throws {
        let backend = makeBackend()
        backend.startError = FakeCaptureError()
        let controller = try await makeCapturing(backend)
        #expect(controller.tiles[0].status == .failed("Capture failed"))
        backend.startError = nil
        controller.update()
        await controller.settled()
        #expect(controller.tiles[0].status == .failed("Capture failed"))
        #expect(backend.started.isEmpty)
        controller.retry(tileID: WatchedApp.chrome.id)
        await controller.settled()
        #expect(controller.tiles[0].status == .live)
    }

    @Test
    func tryAgainRestartsARunningStream() async throws {
        let backend = makeBackend()
        let controller = try await makeCapturing(backend)
        controller.retry(tileID: WatchedApp.chrome.id)
        await controller.settled()
        #expect(backend.started.map { $0.tileID }
            == [WatchedApp.chrome.id, WatchedApp.grokBot.id, WatchedApp.chrome.id])
        #expect(backend.stopped == [WatchedApp.chrome.id])
        #expect(controller.tiles.map { $0.status } == [.live, .live])
    }

    @Test
    func tileSizeSetsTheCaptureResolution() async throws {
        let backend = makeBackend()
        let controller = try await makeCapturing(backend)
        controller.setTileSize(width: 300, height: 200, scale: 2, for: WatchedApp.chrome.id)
        await controller.settled()
        #expect(backend.resized.last == LivePixelSize(width: 600, height: 400))
    }

    @Test
    func clickingATileBringsItsAppToTheFront() async throws {
        let backend = makeBackend()
        let controller = try await makeCapturing(backend)
        controller.bringToFront(tileID: WatchedApp.grokBot.id)
        #expect(backend.broughtToFront == [20])
    }

    @Test
    func watchedAppsAreEditable() async throws {
        let backend = makeBackend()
        let settings = try makeSettings()
        let controller = try await makeCapturing(backend, settings: settings)
        #expect(controller.addWatchedApp(name: "Finder", bundleID: "com.apple.finder"))
        #expect(!controller.addWatchedApp(name: " ", bundleID: ""))
        #expect(!controller.addWatchedApp(name: "Finder", bundleID: "com.apple.finder"))
        await controller.settled()
        #expect(controller.tiles.count == 3)
        #expect(controller.tiles[2].status == .appNotRunning)
        #expect(settings.apps.count == 3)

        controller.removeWatchedApp(id: WatchedApp.chrome.id)
        await controller.settled()
        #expect(!backend.running.contains(WatchedApp.chrome.id))
        #expect(controller.tiles.map { $0.id }.first == WatchedApp.grokBot.id)

        controller.restoreDefaultApps()
        #expect(settings.apps == WatchedApp.defaults)
    }

    /// Polls a condition set by a hop through the main actor.
    private func waitUntil(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(30)
        while !condition() {
            if clock.now >= deadline {
                Issue.record("Timed out waiting for the capture state to update")
                return
            }
            try await clock.sleep(for: .milliseconds(10))
        }
    }
}
