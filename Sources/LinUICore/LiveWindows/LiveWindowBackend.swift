import Foundation

/// The running apps and their windows, as the capture backend sees them.
public struct LiveWindowContent: Equatable, Sendable {
    public var apps: [LiveRunningApp]
    public var windows: [LiveWindowInfo]

    public init(apps: [LiveRunningApp], windows: [LiveWindowInfo]) {
        self.apps = apps
        self.windows = windows
    }
}

/// What to capture for one tile of the panel.
public struct LiveStreamRequest: Equatable, Sendable {
    /// The watched app's id; frames are published under it.
    public var tileID: String
    public var windowID: UInt32
    public var pid: Int32
    public var size: LivePixelSize
    public var framesPerSecond: Int

    public init(
        tileID: String,
        windowID: UInt32,
        pid: Int32,
        size: LivePixelSize,
        framesPerSecond: Int = LiveWindowsSettings.framesPerSecond
    ) {
        self.tileID = tileID
        self.windowID = windowID
        self.pid = pid
        self.size = size
        self.framesPerSecond = framesPerSecond
    }
}

/// Screen capture for the Live windows panel. The macOS app implements it
/// with ScreenCaptureKit; tests use a fake. `LiveWindowsController` calls none
/// of it while Settings › Experimental › Live windows is off.
@MainActor
public protocol LiveWindowBackend: AnyObject {
    /// Whether Screen Recording is allowed. Never prompts.
    func screenRecordingAllowed() -> Bool
    /// Asks macOS for Screen Recording. macOS shows its prompt only the
    /// first time; later calls just return the current answer.
    func requestScreenRecording() -> Bool
    /// The running apps and their windows.
    func content() async throws -> LiveWindowContent
    /// Starts capturing a window, replacing the tile's earlier stream.
    /// `onStop` is called, on any thread, when the stream stops by itself
    /// (window closed, permission revoked), with the error's message.
    func startStream(
        _ request: LiveStreamRequest,
        onStop: @escaping @Sendable (String?) -> Void
    ) async throws
    /// Changes the size and frame rate a running stream captures at.
    func resizeStream(tileID: String, size: LivePixelSize, framesPerSecond: Int) async
    /// Stops the tile's stream and releases it.
    func stopStream(tileID: String) async
    /// Brings the app (and, where possible, the window) to the front.
    func bringToFront(pid: Int32, windowID: UInt32?)
}

/// Screen Recording, as far as the panel knows.
public enum LiveWindowsPermission: Equatable, Sendable {
    /// Not checked: the switch is off.
    case unknown
    case granted
    /// Not allowed, and LinUI hasn't asked yet.
    case notRequested
    /// Asked and not allowed, or revoked later.
    case denied
}

/// What a tile of the panel shows.
public enum LiveWindowStatus: Equatable, Sendable {
    /// Panel collapsed or off screen, LinUI inactive, the tile hidden or
    /// collapsed, its overlay not visible, or no permission: nothing is
    /// captured.
    case paused
    /// Looking up the app and its windows. Ends with any of the others.
    case looking
    case live
    case appNotRunning
    /// Several running apps match; the user picks one.
    case chooseApp
    /// Several windows are open; the user picks one.
    case chooseWindow(pickClosed: Bool)
    case windowMinimized
    case noWindow(pickClosed: Bool)
    /// The stream didn't start or stopped with an error. Not retried until
    /// the user asks or picks another window.
    case failed(String)
}

/// One tile of the panel: a watched app and what it shows.
public struct LiveWindowTile: Identifiable, Equatable, Sendable {
    public var app: WatchedApp
    public var status: LiveWindowStatus
    /// The matched app, once one is.
    public var runningApp: LiveRunningApp?
    /// The window captured, or the one that is minimized.
    public var window: LiveWindowInfo?
    /// The app's windows, for the window picker.
    public var windowChoices: [LiveWindowInfo]
    /// The matching apps, when there are several.
    public var appChoices: [LiveRunningApp]

    public var id: String {
        app.id
    }

    public init(
        app: WatchedApp,
        status: LiveWindowStatus,
        runningApp: LiveRunningApp? = nil,
        window: LiveWindowInfo? = nil,
        windowChoices: [LiveWindowInfo] = [],
        appChoices: [LiveRunningApp] = []
    ) {
        self.app = app
        self.status = status
        self.runningApp = runningApp
        self.window = window
        self.windowChoices = windowChoices
        self.appChoices = appChoices
    }
}
