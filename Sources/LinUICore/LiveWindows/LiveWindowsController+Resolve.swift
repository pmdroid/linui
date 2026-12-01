import Foundation

extension LiveWindowsController {
    /// Finds the watched app's window in `content` and starts, resizes or
    /// stops its stream to match.
    func resolve(_ app: WatchedApp, in content: LiveWindowContent) async -> LiveWindowTile {
        var tile = LiveWindowTile(app: app, status: .appNotRunning)
        let running: LiveRunningApp
        switch LiveAppMatcher.match(app, in: content.apps, chosen: settings.appChoices[app.id]) {
        case .notRunning:
            await stopStream(app.id)
            return tile
        case let .ambiguous(apps):
            await stopStream(app.id)
            tile.status = .chooseApp
            tile.appChoices = apps
            return tile
        case let .running(match):
            running = match
        }
        tile.runningApp = running
        tile.windowChoices = LiveWindowChooser.usable(content.windows, pid: running.pid)
        switch LiveWindowChooser.choose(
            from: content.windows,
            pid: running.pid,
            pick: settings.windowPicks[app.id]
        ) {
        case let .window(window):
            tile.window = window
            tile.status = await stream(window, of: running, for: app.id)
        case let .minimized(window):
            await stopStream(app.id)
            tile.window = window
            tile.status = .windowMinimized
        case let .choose(_, pickClosed):
            await stopStream(app.id)
            tile.status = .chooseWindow(pickClosed: pickClosed)
        case let .none(pickClosed):
            await stopStream(app.id)
            tile.status = .noWindow(pickClosed: pickClosed)
        }
        return tile
    }

    /// Keeps the tile's stream on `window`: resizes a running one, or starts
    /// a new one unless that window's stream failed before.
    private func stream(
        _ window: LiveWindowInfo,
        of app: LiveRunningApp,
        for tileID: String
    ) async -> LiveWindowStatus {
        let box = tileBoxes[tileID] ?? .fallback
        let size = LivePixelSize.fitting(
            windowWidth: window.width,
            windowHeight: window.height,
            boxWidth: box.width,
            boxHeight: box.height,
            scale: box.scale
        )
        let restart = restarts.remove(tileID) != nil
        if let current = streams[tileID], current.windowID == window.id, !restart {
            if size.differsNoticeably(from: current.size) {
                await backend.resizeStream(tileID: tileID, size: size)
                streams[tileID]?.size = size
            }
            return .live
        }
        await stopStream(tileID)
        if failedWindows[tileID] == window.id {
            let previous = tiles.first { $0.id == tileID }?.status
            if case let .failed(message)? = previous {
                return .failed(message)
            }
            return .failed("The capture stopped.")
        }
        failedWindows[tileID] = nil
        let token = UUID()
        let request = LiveStreamRequest(tileID: tileID, windowID: window.id, pid: app.pid, size: size)
        do {
            try await backend.startStream(request) { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.streamStopped(tileID: tileID, token: token, message: message)
                }
            }
        } catch {
            failedWindows[tileID] = window.id
            return .failed(error.localizedDescription)
        }
        // The panel may have been hidden while the stream started.
        streams[tileID] = RunningStream(windowID: window.id, size: size, token: token)
        if !shouldCapture {
            update()
        }
        return .live
    }
}
