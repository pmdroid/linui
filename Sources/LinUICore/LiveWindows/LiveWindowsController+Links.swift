import Foundation

/// Finds the window a link just opened in by comparing an app's windows
/// before and after the link was handed over. Free of ScreenCaptureKit.
public enum LinkWindowFinder {
    /// A window that wasn't there before (Chrome had none open, launched, or
    /// opened a new one), else one whose title changed: a window's title is
    /// its active tab's, and the new tab becomes the active one. Only
    /// on-screen windows count; the first in `after`'s order wins. Nil when
    /// nothing changed yet.
    public static func window(before: [LiveWindowInfo], after: [LiveWindowInfo]) -> LiveWindowInfo? {
        let titles = Dictionary(before.map { ($0.id, $0.title) }) { first, _ in first }
        let visible = after.filter(\.isOnScreen)
        if let new = visible.first(where: { titles[$0.id] == nil }) {
            return new
        }
        return visible.first { window in
            titles[window.id].map { $0 != window.title } ?? false
        }
    }
}

extension LiveWindowsController {
    /// The running copies of a watched app and their document windows.
    struct LinkWindows {
        var apps: [LiveRunningApp]
        var windows: [LiveWindowInfo]
    }

    /// The tile links open in: the watched app with Chrome's bundle id. When
    /// it was removed from the watched apps, Google Chrome is added back.
    @discardableResult
    public func ensureChromeTile() -> WatchedApp {
        let bundleID = WatchedApp.chrome.bundleID ?? ""
        if let app = watchedApps
            .first(where: { $0.bundleID?.caseInsensitiveCompare(bundleID) == .orderedSame })
        {
            return app
        }
        var app = WatchedApp.chrome
        if watchedApps.contains(where: { $0.id == app.id }) {
            app.id = UUID().uuidString
        }
        setWatchedApps(watchedApps + [app])
        return app
    }

    /// Opens a link in Chrome with `open` and shows it in the panel: the
    /// Chrome tile comes back if it was removed, the panel expands, and the
    /// tile follows the window that took the link once it shows up (Chrome
    /// may still be launching). Without Screen Recording the panel asks for
    /// it and nothing is followed.
    ///
    /// - Parameter open: hands the link to Chrome; false when it couldn't.
    /// - Returns: `open`'s answer. False means nothing opened, and the caller
    ///   falls back to the default browser.
    public func showOpenedLink(_ open: () async -> Bool) async -> Bool {
        guard isArmed else {
            return await open()
        }
        let token = UUID()
        linkFollow = token
        let app = ensureChromeTile()
        setPanelExpanded(true)
        let before = await linkWindows(of: app)
        guard await open() else {
            return false
        }
        await followLinkWindow(of: app, before: before?.windows ?? [], token: token)
        return true
    }

    /// Looks until the window with the link shows up, then points the tile
    /// at it. Stops early when another link is opened or the panel can't
    /// capture. When no window changed (the link was already the active
    /// tab), the tile keeps the window it had.
    private func followLinkWindow(of app: WatchedApp, before: [LiveWindowInfo], token: UUID) async {
        for attempt in 0 ..< max(linkPollAttempts, 1) {
            if attempt > 0 {
                try? await Task.sleep(for: linkPollInterval)
            }
            guard linkFollow == token, isArmed, permission == .granted else {
                return
            }
            guard let now = await linkWindows(of: app) else {
                continue
            }
            if let window = LinkWindowFinder.window(before: before, after: now.windows) {
                guard linkFollow == token, watchedApps.contains(where: { $0.id == app.id }) else {
                    return
                }
                if now.apps.count > 1, let owner = now.apps.first(where: { $0.pid == window.pid }) {
                    settings.appChoices[app.id] = LiveAppChoice(owner)
                }
                pickWindow(window, for: app.id)
                linkFollow = nil
                return
            }
        }
        if linkFollow == token {
            linkFollow = nil
        }
    }

    /// The app's document windows in the backend's order. Nil without
    /// Screen Recording (no prompt) or when listing failed.
    private func linkWindows(of app: WatchedApp) async -> LinkWindows? {
        guard permission == .granted, let content = try? await backend.content() else {
            return nil
        }
        var apps = LiveAppMatcher.candidates(for: app, in: content.apps)
        let regular = apps.filter(\.isRegular)
        if !regular.isEmpty {
            apps = regular
        }
        let pids = Set(apps.map(\.pid))
        let windows = content.windows.filter { window in
            pids.contains(window.pid) && LiveWindowChooser.isDocumentWindow(window)
        }
        return LinkWindows(apps: apps, windows: windows)
    }
}
