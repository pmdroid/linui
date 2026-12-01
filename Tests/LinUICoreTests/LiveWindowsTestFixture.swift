#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation
import LinUICore
import Testing

/// Chrome and Grok Bot running with one window each, and controllers over
/// fake backends, for the interaction and layout tests.
@MainActor
protocol LiveWindowsTestFixture {}

@MainActor
extension LiveWindowsTestFixture {
    var chrome: LiveRunningApp {
        LiveRunningApp(pid: 10, bundleID: "com.google.Chrome", name: "Google Chrome", isRegular: true)
    }

    var grok: LiveRunningApp {
        LiveRunningApp(pid: 20, bundleID: "ai.example.grokbot", name: "Grok Bot", isRegular: true)
    }

    /// At (200, 90) on screen.
    var chromeWindow: LiveWindowInfo {
        LiveWindowInfo(
            id: 1,
            pid: 10,
            title: "PR #1287",
            isOnScreen: true,
            width: 1200,
            height: 800,
            originX: 200,
            originY: 90
        )
    }

    var grokWindow: LiveWindowInfo {
        LiveWindowInfo(id: 2, pid: 20, title: "Review", isOnScreen: true, width: 600, height: 900)
    }

    /// Chrome's picture in a 360 × 400 tile: 0.3 scale, bars of 80 pt.
    var tileGeometry: LiveStreamGeometry {
        LiveStreamGeometry(
            viewSize: CGSize(width: 360, height: 400),
            windowSize: CGSize(width: 1200, height: 800)
        )
    }

    var chromeID: String {
        WatchedApp.chrome.id
    }

    var grokID: String {
        WatchedApp.grokBot.id
    }

    func makeSettings() throws -> LiveWindowsSettings {
        let name = "LiveWindowsTestFixture.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return LiveWindowsSettings(defaults: defaults)
    }

    func makeBackend() -> FakeLiveWindowBackend {
        let backend = FakeLiveWindowBackend()
        backend.contentResult = .success(LiveWindowContent(
            apps: [chrome, grok],
            windows: [chromeWindow, grokWindow]
        ))
        return backend
    }

    func makeController(
        _ backend: FakeLiveWindowBackend,
        input: FakeLiveInputBackend,
        settings: LiveWindowsSettings? = nil,
        idleDelay: Duration = .seconds(60)
    ) throws -> LiveWindowsController {
        try LiveWindowsController(
            backend: backend,
            input: input,
            settings: settings ?? makeSettings(),
            refreshInterval: nil,
            idleDelay: idleDelay
        )
    }

    /// Armed, Screen Recording granted, panel on screen, LinUI active.
    func makeCapturing(
        _ backend: FakeLiveWindowBackend,
        input: FakeLiveInputBackend,
        settings: LiveWindowsSettings? = nil,
        idleDelay: Duration = .seconds(60)
    ) async throws -> LiveWindowsController {
        let controller = try makeController(backend, input: input, settings: settings, idleDelay: idleDelay)
        controller.setArmed(true)
        controller.panelDidAppear()
        await controller.settled()
        return controller
    }

    /// Polls a condition set by a hop through the main actor.
    func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > deadline {
                Issue.record("Timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
