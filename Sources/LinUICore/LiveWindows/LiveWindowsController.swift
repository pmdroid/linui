import Foundation
import Observation

/// The Live windows panel (Settings › Experimental): which watched apps'
/// windows to capture, and when.
///
/// Off by default. While the switch is off (`isArmed` false) it never
/// touches the backend: no permission check, no Screen Recording prompt, no
/// capture. With it on, it captures only while `shouldCapture` is true: Screen
/// Recording allowed, the panel expanded and on screen, and LinUI the active
/// app. Otherwise every stream is stopped and released, not paused.
///
/// Changes are applied by one reconcile at a time (`update()`), so stream
/// starts and stops never overlap.
@MainActor
@Observable
public final class LiveWindowsController {
    /// Settings › Experimental › Live windows.
    public private(set) var isArmed: Bool
    public private(set) var permission: LiveWindowsPermission = .unknown
    public private(set) var watchedApps: [WatchedApp]
    /// One per watched app, in the same order.
    public private(set) var tiles: [LiveWindowTile]
    /// The panel's open or collapsed state, remembered across launches.
    public private(set) var isPanelExpanded: Bool
    public private(set) var isAppActive = true
    /// How many main windows show the panel right now.
    public private(set) var panelsOnScreen = 0
    /// Settings › Experimental › Open links in embedded Chrome.
    public private(set) var opensLinksInChrome: Bool

    @ObservationIgnored let backend: any LiveWindowBackend
    @ObservationIgnored let settings: LiveWindowsSettings
    @ObservationIgnored private let refreshInterval: Duration?
    @ObservationIgnored var streams: [String: RunningStream] = [:]
    /// Windows whose stream failed, per tile: not restarted on their own.
    @ObservationIgnored var failedWindows: [String: UInt32] = [:]
    @ObservationIgnored var tileBoxes: [String: TileBox] = [:]
    /// Tiles whose running stream Try Again restarts.
    @ObservationIgnored var restarts: Set<String> = []
    @ObservationIgnored private var needsReconcile = false
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// How often, and how many times, to look for the window a link opened
    /// in (`showOpenedLink`). Chrome can take a few seconds to launch.
    @ObservationIgnored public var linkPollInterval: Duration = .milliseconds(400)
    @ObservationIgnored public var linkPollAttempts = 25
    /// The latest `showOpenedLink`; an earlier one stops following.
    @ObservationIgnored var linkFollow: UUID?

    struct RunningStream {
        var windowID: UInt32
        var size: LivePixelSize
        var token: UUID
    }

    /// A tile's size in points and the screen's scale.
    struct TileBox: Equatable {
        var width: Double
        var height: Double
        var scale: Double

        static let fallback = TileBox(width: 360, height: 240, scale: 2)
    }

    /// - Parameter refreshInterval: how often to look for apps and windows
    ///   again while capturing, so a launched app or a minimized window
    ///   shows up. Nil only rechecks on changes (tests).
    public init(
        backend: any LiveWindowBackend,
        settings: LiveWindowsSettings = LiveWindowsSettings(),
        refreshInterval: Duration? = .seconds(5)
    ) {
        self.backend = backend
        self.settings = settings
        self.refreshInterval = refreshInterval
        isArmed = settings.isEnabled
        isPanelExpanded = settings.isPanelExpanded
        opensLinksInChrome = settings.opensLinksInChrome
        let apps = settings.apps
        watchedApps = apps
        tiles = apps.map { LiveWindowTile(app: $0, status: .paused) }
        if isArmed {
            checkPermission()
        }
    }

    /// True while the panel should show live windows. Each part is a reason
    /// to stop every stream.
    public var shouldCapture: Bool {
        isArmed && permission == .granted && isPanelExpanded && panelsOnScreen > 0 && isAppActive
    }

    /// Whether the main window shows the panel at all.
    public var showsPanel: Bool {
        isArmed
    }

    // MARK: Inputs

    /// The Settings switch. Off stops every stream at once and forgets the
    /// permission state; on checks it without prompting.
    public func setArmed(_ armed: Bool) {
        guard armed != isArmed else {
            return
        }
        isArmed = armed
        settings.isEnabled = armed
        if armed {
            checkPermission()
        } else {
            permission = .unknown
        }
        update()
    }

    /// Asks macOS for Screen Recording. Only from a button the user pressed
    /// with the switch on.
    public func requestPermission() {
        guard isArmed else {
            return
        }
        settings.permissionRequested = true
        permission = backend.requestScreenRecording() ? .granted : .denied
        update()
    }

    /// Checks Screen Recording again, without prompting: after the user
    /// comes back from System Settings, or presses Try Again.
    public func checkPermission() {
        guard isArmed else {
            return
        }
        if backend.screenRecordingAllowed() {
            permission = .granted
        } else {
            permission = settings.permissionRequested ? .denied : .notRequested
        }
    }

    public func setOpensLinksInChrome(_ opens: Bool) {
        opensLinksInChrome = opens
        settings.opensLinksInChrome = opens
    }

    public func setPanelExpanded(_ expanded: Bool) {
        guard expanded != isPanelExpanded else {
            return
        }
        isPanelExpanded = expanded
        settings.isPanelExpanded = expanded
        update()
    }

    /// A main window's panel appeared.
    public func panelDidAppear() {
        panelsOnScreen += 1
        update()
    }

    /// A main window's panel disappeared (window closed, switch off).
    public func panelDidDisappear() {
        panelsOnScreen = max(panelsOnScreen - 1, 0)
        update()
    }

    /// LinUI became or stopped being the active app. Becoming active checks
    /// the permission again, in case it changed in System Settings.
    public func setAppActive(_ active: Bool) {
        guard active != isAppActive else {
            return
        }
        isAppActive = active
        if active {
            checkPermission()
        }
        update()
    }

    /// The size a tile has on screen, which the stream's resolution follows.
    public func setTileSize(width: Double, height: Double, scale: Double, for tileID: String) {
        let box = TileBox(width: width, height: height, scale: scale)
        guard tileBoxes[tileID] != box else {
            return
        }
        tileBoxes[tileID] = box
        if streams[tileID] != nil {
            update()
        }
    }

    /// Looks again: after a failure, or for an app that wasn't running. A
    /// tile's running stream starts over.
    public func retry(tileID: String? = nil) {
        if let tileID {
            failedWindows[tileID] = nil
            restarts.insert(tileID)
        } else {
            failedWindows = [:]
        }
        checkPermission()
        update()
    }

    /// Shows this window for the tile from now on, while it's there.
    public func pickWindow(_ window: LiveWindowInfo, for tileID: String) {
        settings.windowPicks[tileID] = LiveWindowPick(window)
        failedWindows[tileID] = nil
        update()
    }

    /// Uses this app when several running apps match the tile's watched app.
    public func pickApp(_ app: LiveRunningApp, for tileID: String) {
        settings.appChoices[tileID] = LiveAppChoice(app)
        settings.windowPicks[tileID] = nil
        update()
    }

    /// Brings the tile's app, and its window where possible, to the front.
    /// The panel is view-only: no click or key is sent to the window.
    public func bringToFront(tileID: String) {
        guard isArmed, let tile = tiles.first(where: { $0.id == tileID }),
              let app = tile.runningApp
        else {
            return
        }
        backend.bringToFront(pid: app.pid, windowID: tile.window?.id)
    }

    // MARK: Watched apps

    /// Adds an app by name and/or bundle id. False when both are empty or
    /// the same app is already watched.
    @discardableResult
    public func addWatchedApp(name: String, bundleID: String?) -> Bool {
        let app = WatchedApp(name: name, bundleID: bundleID)
        let duplicate = watchedApps.contains { existing in
            existing.bundleID?.lowercased() == app.bundleID?.lowercased()
                && LiveAppMatcher.normalizedName(existing.name) == LiveAppMatcher.normalizedName(app.name)
        }
        guard !app.isEmpty, !duplicate else {
            return false
        }
        setWatchedApps(watchedApps + [app])
        return true
    }

    public func removeWatchedApp(id: String) {
        setWatchedApps(watchedApps.filter { $0.id != id })
        settings.windowPicks[id] = nil
        settings.appChoices[id] = nil
    }

    public func restoreDefaultApps() {
        setWatchedApps(WatchedApp.defaults)
    }

    func setWatchedApps(_ apps: [WatchedApp]) {
        watchedApps = apps
        settings.apps = apps
        tiles = apps.map { app in
            tiles.first { $0.id == app.id } ?? LiveWindowTile(
                app: app,
                status: shouldCapture ? .looking : .paused
            )
        }
        update()
    }

    // MARK: Reconcile

    /// Applies the current state: starts, resizes or stops streams. Calls
    /// made while one runs are folded into one more pass.
    public func update() {
        needsReconcile = true
        guard drainTask == nil else {
            return
        }
        drainTask = Task { [weak self] in
            await self?.drain()
        }
    }

    /// Returns once no reconcile is pending (tests).
    public func settled() async {
        while let task = drainTask {
            await task.value
        }
    }

    private func drain() async {
        while needsReconcile {
            needsReconcile = false
            await reconcile()
        }
        drainTask = nil
    }

    private func reconcile() async {
        guard shouldCapture else {
            stopRefreshing()
            await stopAllStreams()
            tiles = watchedApps.map { app in
                var tile = tiles.first { $0.id == app.id } ?? LiveWindowTile(app: app, status: .paused)
                tile.status = .paused
                return tile
            }
            return
        }
        startRefreshing()
        if tiles.contains(where: { $0.status == .paused }) {
            tiles = tiles.map { tile in
                var tile = tile
                if tile.status == .paused {
                    tile.status = .looking
                }
                return tile
            }
        }
        let content: LiveWindowContent
        do {
            content = try await backend.content()
        } catch {
            await contentFailed(error)
            return
        }
        for app in watchedApps {
            guard shouldCapture else {
                // Paused while looking: the next pass stops everything.
                needsReconcile = true
                return
            }
            let tile = await resolve(app, in: content)
            if let index = tiles.firstIndex(where: { $0.id == app.id }) {
                tiles[index] = tile
            }
        }
        for tileID in streams.keys where !watchedApps.contains(where: { $0.id == tileID }) {
            await stopStream(tileID)
        }
    }

    /// Listing windows failed: usually Screen Recording was turned off.
    private func contentFailed(_ error: any Error) async {
        await stopAllStreams()
        if !backend.screenRecordingAllowed() {
            permission = settings.permissionRequested ? .denied : .notRequested
            stopRefreshing()
            tiles = tiles.map { LiveWindowTile(app: $0.app, status: .paused) }
            return
        }
        tiles = tiles.map { LiveWindowTile(app: $0.app, status: .failed(error.localizedDescription)) }
    }

    private func startRefreshing() {
        guard refreshTask == nil, let interval = refreshInterval else {
            return
        }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else {
                    return
                }
                update()
            }
        }
    }

    private func stopRefreshing() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func stopAllStreams() async {
        for tileID in streams.keys.sorted() {
            await stopStream(tileID)
        }
    }

    func stopStream(_ tileID: String) async {
        guard streams.removeValue(forKey: tileID) != nil else {
            return
        }
        await backend.stopStream(tileID: tileID)
    }

    /// A stream stopped by itself. Ignores streams already replaced.
    func streamStopped(tileID: String, token: UUID, message: String?) {
        guard let stream = streams[tileID], stream.token == token else {
            return
        }
        streams[tileID] = nil
        failedWindows[tileID] = stream.windowID
        if isArmed, !backend.screenRecordingAllowed() {
            permission = settings.permissionRequested ? .denied : .notRequested
        }
        if let index = tiles.firstIndex(where: { $0.id == tileID }) {
            tiles[index].status = .failed(message ?? "The capture stopped.")
        }
        update()
    }
}
