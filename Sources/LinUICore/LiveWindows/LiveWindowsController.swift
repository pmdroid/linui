#if canImport(CoreGraphics)
    import CoreGraphics
#endif
import Foundation
import Observation

/// The Live windows panel (Settings › Experimental): which watched apps'
/// windows to capture, when, how they are laid out, and where clicks and
/// keys in a picture go.
///
/// Off by default. While the switch is off (`isArmed` false) it never
/// touches either backend: no permission check, no Screen Recording or
/// Accessibility prompt, no capture, no event. With it on, a tile captures
/// only while `capturesTile(_:)` is true: Screen Recording allowed, the app
/// not hidden, and either its overlay visible (popped out) or the panel
/// expanded, on screen, LinUI the active app and the tile not collapsed.
/// Otherwise its stream is stopped and released, not paused.
///
/// Changes are applied by one reconcile at a time (`update()`), so stream
/// starts and stops never overlap.
@MainActor
@Observable
public final class LiveWindowsController {
    /// Settings › Experimental › Live windows.
    public internal(set) var isArmed: Bool
    /// Screen Recording.
    public internal(set) var permission: LiveWindowsPermission = .unknown
    public internal(set) var watchedApps: [WatchedApp]
    /// One per watched app, in the same order.
    public internal(set) var tiles: [LiveWindowTile]
    /// The panel's open or collapsed state, remembered across launches.
    public internal(set) var isPanelExpanded: Bool
    public internal(set) var isAppActive = true
    /// How many main windows show the panel right now.
    public internal(set) var panelsOnScreen = 0
    /// Panel width, tile split, zoom, hidden, collapsed and popped-out apps.
    public internal(set) var layout: LiveWindowsLayout
    /// How far each zoomed picture is scrolled, in view points. Not saved.
    public internal(set) var pans: [String: CGPoint] = [:]
    /// Popped-out apps whose overlay is on screen and not covered.
    public internal(set) var overlaysVisible: Set<String> = []
    /// The tile whose picture has keyboard focus: clicks and keys go to
    /// its window. Esc releases it.
    public internal(set) var interactingTileID: String?
    /// Accessibility, which posting events needs. `.unknown` until the
    /// first interaction (or while the switch is off).
    public internal(set) var inputPermission: LiveWindowsPermission = .unknown
    /// The tile explaining why Accessibility is needed, after a first click.
    public internal(set) var accessibilityPromptTileID: String?
    public internal(set) var inputDelivery: LiveInputDelivery
    /// Settings › Experimental › Open links in embedded Chrome.
    public private(set) var opensLinksInChrome: Bool

    @ObservationIgnored let backend: any LiveWindowBackend
    @ObservationIgnored let input: (any LiveInputBackend)?
    @ObservationIgnored let settings: LiveWindowsSettings
    @ObservationIgnored private let refreshInterval: Duration?
    @ObservationIgnored let idleDelay: Duration
    @ObservationIgnored var streams: [String: RunningStream] = [:]
    /// Windows whose stream failed, per tile: not restarted on their own.
    @ObservationIgnored var failedWindows: [String: UInt32] = [:]
    @ObservationIgnored var tileBoxes: [String: TileBox] = [:]
    /// Tiles whose running stream Try Again restarts.
    @ObservationIgnored var restarts: Set<String> = []
    /// True from an interaction's last input until `idleDelay` passed: the
    /// interacting tile streams at the higher frame rate.
    @ObservationIgnored var isInputBoosted = false
    @ObservationIgnored var lastInput = ContinuousClock.now
    @ObservationIgnored var idleTask: Task<Void, Never>?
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
        var framesPerSecond: Int
        var token: UUID
    }

    /// A tile's size in points and the screen's scale.
    struct TileBox: Equatable {
        var width: Double
        var height: Double
        var scale: Double

        static let fallback = TileBox(width: 360, height: 240, scale: 2)
    }

    /// - Parameters:
    ///   - input: posts clicks and keys; nil leaves every picture view-only.
    ///   - refreshInterval: how often to look for apps and windows again
    ///     while capturing, so a launched app or a minimized window shows
    ///     up. Nil only rechecks on changes (tests).
    ///   - idleDelay: how long after the last input an interacting tile
    ///     drops back to the idle frame rate.
    public init(
        backend: any LiveWindowBackend,
        input: (any LiveInputBackend)? = nil,
        settings: LiveWindowsSettings = LiveWindowsSettings(),
        refreshInterval: Duration? = .seconds(5),
        idleDelay: Duration = .seconds(3)
    ) {
        self.backend = backend
        self.input = input
        self.settings = settings
        self.refreshInterval = refreshInterval
        self.idleDelay = idleDelay
        isArmed = settings.isEnabled
        isPanelExpanded = settings.isPanelExpanded
        opensLinksInChrome = settings.opensLinksInChrome
        layout = settings.layout
        inputDelivery = settings.inputDelivery
        let apps = settings.apps
        watchedApps = apps
        tiles = apps.map { LiveWindowTile(app: $0, status: .paused) }
        if isArmed {
            checkPermission()
        }
    }

    /// True while the sidebar panel should show live windows. Each part is
    /// a reason to stop its streams.
    public var shouldCapture: Bool {
        isArmed && permission == .granted && isPanelExpanded && panelsOnScreen > 0 && isAppActive
    }

    /// Whether the tile's window is captured: in the panel while it shows
    /// it (`shouldCapture`, not collapsed), or in its overlay while that is
    /// visible, whether or not the panel is open or LinUI active.
    public func capturesTile(_ id: String) -> Bool {
        guard isArmed, permission == .granted, !layout.hidden.contains(id) else {
            return false
        }
        if layout.poppedOut.contains(id) {
            return overlaysVisible.contains(id)
        }
        return shouldCapture && !layout.collapsed.contains(id)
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
            releaseInteraction()
            permission = .unknown
            inputPermission = .unknown
            accessibilityPromptTileID = nil
            overlaysVisible = []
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
    /// the permissions again, in case they changed in System Settings.
    /// Becoming inactive ends interaction with a panel tile; an overlay keeps
    /// it, since it takes keys without activating LinUI, and so does the
    /// raise fallback, which activates the source app on purpose and gives
    /// focus back once input pauses.
    public func setAppActive(_ active: Bool) {
        guard active != isAppActive else {
            return
        }
        isAppActive = active
        if active {
            checkPermission()
            checkInputPermission()
        } else if let tileID = interactingTileID, !layout.poppedOut.contains(tileID),
                  inputDelivery == .background
        {
            endInteraction(tileID: tileID)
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

    /// Brings the tile's app, and its window where possible, to the front:
    /// what a click does while Accessibility is off.
    public func bringToFront(tileID: String) {
        guard isArmed, let tile = tiles.first(where: { $0.id == tileID }),
              let app = tile.runningApp
        else {
            return
        }
        backend.bringToFront(pid: app.pid, windowID: tile.window?.id)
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
        endInteractionIfGone()
    }

    private func reconcile() async {
        let capturing = Set(watchedApps.map(\.id).filter { capturesTile($0) })
        for tileID in streams.keys.sorted() where !capturing.contains(tileID) {
            await stopStream(tileID)
        }
        let statuses = tiles.map { tile in
            if !capturing.contains(tile.id) {
                return LiveWindowStatus.paused
            }
            return tile.status == .paused ? .looking : tile.status
        }
        if statuses != tiles.map(\.status) {
            tiles = zip(tiles, statuses).map { tile, status in
                var tile = tile
                tile.status = status
                return tile
            }
        }
        guard !capturing.isEmpty else {
            stopRefreshing()
            return
        }
        startRefreshing()
        let content: LiveWindowContent
        do {
            content = try await backend.content()
        } catch {
            await contentFailed(error)
            return
        }
        for app in watchedApps where capturing.contains(app.id) {
            guard capturesTile(app.id) else {
                // Paused while looking: the next pass stops it.
                needsReconcile = true
                continue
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
        tiles = tiles.map { tile in
            LiveWindowTile(
                app: tile.app,
                status: capturesTile(tile.id) ? .failed(error.localizedDescription) : .paused
            )
        }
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
