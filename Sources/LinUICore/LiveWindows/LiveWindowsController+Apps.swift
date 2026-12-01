import Foundation

/// Settings › Experimental › Watched apps.
public extension LiveWindowsController {
    /// Adds an app by name and/or bundle id. False when both are empty or
    /// the same app is already watched.
    @discardableResult
    func addWatchedApp(name: String, bundleID: String?) -> Bool {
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

    func removeWatchedApp(id: String) {
        setWatchedApps(watchedApps.filter { $0.id != id })
        settings.windowPicks[id] = nil
        settings.appChoices[id] = nil
        if interactingTileID == id {
            endInteraction(tileID: id)
        }
        overlaysVisible.remove(id)
        pans[id] = nil
        changeLayout { $0.forget(id) }
    }

    func restoreDefaultApps() {
        setWatchedApps(WatchedApp.defaults)
    }

    internal func setWatchedApps(_ apps: [WatchedApp]) {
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
}
