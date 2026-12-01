import Foundation
import LinUICore
import Testing

/// `LiveWindowsController.showOpenedLink`: a link opened in Chrome shows in
/// the panel, on the window that took it.
@MainActor
struct LiveWindowsLinkTests {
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
    private let grokWindow = LiveWindowInfo(
        id: 2,
        pid: 20,
        title: "Review",
        isOnScreen: true,
        width: 600,
        height: 900
    )

    private func chromeWindow(_ id: UInt32, _ title: String) -> LiveWindowInfo {
        LiveWindowInfo(id: id, pid: 10, title: title, isOnScreen: true, width: 1200, height: 800)
    }

    private func makeSettings() throws -> LiveWindowsSettings {
        let name = "LiveWindowsLinkTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return LiveWindowsSettings(defaults: defaults)
    }

    /// Armed, permission granted, panel on screen, LinUI active.
    private func makeCapturing(
        _ backend: FakeLiveWindowBackend,
        settings: LiveWindowsSettings
    ) async -> LiveWindowsController {
        let controller = LiveWindowsController(backend: backend, settings: settings, refreshInterval: nil)
        controller.linkPollInterval = .milliseconds(1)
        controller.setArmed(true)
        controller.panelDidAppear()
        await controller.settled()
        return controller
    }

    private func content(_ apps: [LiveRunningApp], _ windows: [LiveWindowInfo]) -> LiveWindowContent {
        LiveWindowContent(apps: apps, windows: windows)
    }

    @Test
    func theTileFollowsTheWindowThatTookTheNewTab() async throws {
        let settings = try makeSettings()
        let backend = FakeLiveWindowBackend()
        backend.contentResult = .success(content(
            [chrome, grok],
            [chromeWindow(1, "PR #1287"), chromeWindow(3, "Docs"), grokWindow]
        ))
        let controller = await makeCapturing(backend, settings: settings)
        #expect(controller.tiles.first?.status == .chooseWindow(pickClosed: false))
        controller.setPanelExpanded(false)
        await controller.settled()

        var opened = 0
        let result = await controller.showOpenedLink {
            opened += 1
            // Chrome's last active window gets the tab, and its title.
            backend.contentResult = .success(content(
                [chrome, grok],
                [chromeWindow(1, "PR #1287"), chromeWindow(3, "pmdroid/linui"), grokWindow]
            ))
            return true
        }
        await controller.settled()

        #expect(result)
        #expect(opened == 1)
        #expect(controller.isPanelExpanded)
        #expect(settings.windowPicks[WatchedApp.chrome.id]?.windowID == 3)
        #expect(controller.tiles.first?.status == .live)
        #expect(controller.tiles.first?.window?.id == 3)
        #expect(backend.started.last { $0.tileID == WatchedApp.chrome.id }?.windowID == 3)
    }

    @Test
    func chromeNotRunningIsAttachedOnceItsWindowAppears() async throws {
        let backend = FakeLiveWindowBackend()
        backend.contentResult = .success(content([grok], [grokWindow]))
        let controller = try await makeCapturing(backend, settings: makeSettings())
        #expect(controller.tiles.first?.status == .appNotRunning)

        let result = await controller.showOpenedLink {
            // Launching: running without a window, then the window.
            backend.upcomingContent = [
                content([chrome, grok], [grokWindow]),
                content([chrome, grok], [grokWindow]),
                content([chrome, grok], [chromeWindow(7, "Linear"), grokWindow]),
            ]
            return true
        }
        await controller.settled()

        #expect(result)
        #expect(controller.tiles.first?.status == .live)
        #expect(controller.tiles.first?.window?.id == 7)
        #expect(backend.started.contains { $0.tileID == WatchedApp.chrome.id && $0.windowID == 7 })
    }

    @Test
    func aRemovedChromeTileComesBack() async throws {
        let backend = FakeLiveWindowBackend()
        backend.contentResult = .success(content([chrome, grok], [chromeWindow(1, "A"), grokWindow]))
        let controller = try await makeCapturing(backend, settings: makeSettings())
        controller.removeWatchedApp(id: WatchedApp.chrome.id)
        #expect(controller.tiles.map { $0.id } == [WatchedApp.grokBot.id])

        _ = await controller.showOpenedLink {
            backend.contentResult = .success(content([chrome, grok], [chromeWindow(1, "B"), grokWindow]))
            return true
        }
        await controller.settled()

        #expect(controller.watchedApps.map { $0.id } == [WatchedApp.grokBot.id, WatchedApp.chrome.id])
        #expect(controller.tiles.last?.status == .live)
        #expect(controller.tiles.last?.window?.id == 1)
    }

    @Test
    func chromeThatCannotOpenTheLinkIsNotFollowed() async throws {
        let backend = FakeLiveWindowBackend()
        backend.contentResult = .success(content([chrome], [chromeWindow(1, "A")]))
        let settings = try makeSettings()
        let controller = await makeCapturing(backend, settings: settings)
        let calls = backend.contentCalls

        let result = await controller.showOpenedLink { false }
        await controller.settled()

        #expect(result == false)
        #expect(settings.windowPicks.isEmpty)
        // Only the look before opening; no following afterwards.
        #expect(backend.contentCalls == calls + 1)
    }

    @Test
    func withoutScreenRecordingTheLinkOpensAndNothingIsCaptured() async throws {
        let backend = FakeLiveWindowBackend()
        backend.allowed = false
        let controller = try LiveWindowsController(
            backend: backend,
            settings: makeSettings(),
            refreshInterval: nil
        )
        controller.setArmed(true)
        controller.setPanelExpanded(false)
        controller.panelDidAppear()
        await controller.settled()

        var opened = false
        let result = await controller.showOpenedLink {
            opened = true
            return true
        }
        await controller.settled()

        #expect(result && opened)
        #expect(controller.isPanelExpanded)
        #expect(controller.permission == .notRequested)
        #expect(backend.permissionRequests == 0)
        #expect(backend.contentCalls == 0)
    }

    @Test
    func noChangedWindowKeepsTheTileAsItWas() async throws {
        let backend = FakeLiveWindowBackend()
        backend.contentResult = .success(content(
            [chrome],
            [chromeWindow(1, "Same"), chromeWindow(3, "Other")]
        ))
        let settings = try makeSettings()
        let controller = await makeCapturing(backend, settings: settings)
        controller.linkPollAttempts = 3

        let result = await controller.showOpenedLink { true }
        await controller.settled()

        #expect(result)
        #expect(settings.windowPicks.isEmpty)
        #expect(controller.tiles.first?.status == .chooseWindow(pickClosed: false))
    }
}
