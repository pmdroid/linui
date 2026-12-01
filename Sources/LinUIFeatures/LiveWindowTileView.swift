#if os(macOS)
    import LinUICore
    import SwiftUI

    /// One watched app in the Live windows panel: its live picture, or why
    /// there is none and what to do about it.
    struct LiveWindowTileView: View {
        let tile: LiveWindowTile
        let liveWindows: LiveWindowsController
        @Environment(LiveWindowFrames.self) private var frames: LiveWindowFrames?
        @Environment(\.displayScale) private var displayScale

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                header
                GeometryReader { proxy in
                    sizedPicture(proxy.size)
                }
                if tile.status == .live {
                    Text("Click to bring \(tile.app.title) to the front")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
            }
            .frame(maxHeight: .infinity)
        }

        /// The picture at the tile's size. The stream follows the size once
        /// it settles (a window resize), not on every step.
        private func sizedPicture(_ size: CGSize) -> some View {
            picture
                .frame(width: size.width, height: size.height)
                .task(id: size) {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled else {
                        return
                    }
                    liveWindows.setTileSize(
                        width: Double(size.width),
                        height: Double(size.height),
                        scale: Double(displayScale),
                        for: tile.id
                    )
                }
        }

        private var header: some View {
            HStack(spacing: 6) {
                Text(tile.app.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let title = tile.window?.title, !title.isEmpty {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if tile.windowChoices.count > 1 {
                    windowMenu
                        .controlSize(.small)
                        .fixedSize()
                }
                Circle()
                    .fill(tile.status == .live ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
                    .accessibilityLabel(tile.status == .live ? "Live" : "Not live")
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
        }

        /// The window picker: the app's windows, on screen first.
        private var windowMenu: some View {
            Menu("Window") {
                ForEach(tile.windowChoices) { window in
                    Button {
                        liveWindows.pickWindow(window, for: tile.id)
                    } label: {
                        Text(windowTitle(window))
                    }
                }
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .help("Pick which \(tile.app.title) window to show")
        }

        private func windowTitle(_ window: LiveWindowInfo) -> String {
            let title = window.title.isEmpty ? "Untitled window" : window.title
            return window.isOnScreen ? title : "\(title) (minimized)"
        }

        @ViewBuilder
        private var picture: some View {
            switch tile.status {
            case .live:
                livePicture
            case .paused:
                emptyState(
                    "Paused",
                    systemImage: "pause.circle",
                    detail: "Capture resumes when LinUI is active."
                ) {
                    EmptyView()
                }
            case .looking:
                ProgressView()
                    .controlSize(.small)
            case .appNotRunning:
                emptyState(
                    "\(tile.app.title) isn't running",
                    systemImage: "app.dashed",
                    detail: "Open it, then try again."
                ) {
                    retryButton
                }
            case .chooseApp:
                emptyState(
                    "Several apps match \(tile.app.title)",
                    systemImage: "square.on.square",
                    detail: "Pick the one to show."
                ) {
                    appMenu
                }
            case let .chooseWindow(pickClosed):
                emptyState(
                    pickClosed ? "The window you picked closed" : "Pick a window",
                    systemImage: "macwindow.on.rectangle",
                    detail: "\(tile.app.title) has several windows open."
                ) {
                    windowMenu
                        .fixedSize()
                }
            case .windowMinimized:
                emptyState(
                    "The window is minimized",
                    systemImage: "arrow.down.right.and.arrow.up.left",
                    detail: "Or it is on another Space. Show it, or pick another window."
                ) {
                    HStack {
                        Button("Show Window") {
                            liveWindows.bringToFront(tileID: tile.id)
                        }
                        if tile.windowChoices.count > 1 {
                            windowMenu
                                .fixedSize()
                        }
                        retryButton
                    }
                }
            case let .noWindow(pickClosed):
                emptyState(
                    pickClosed ? "The window closed" : "No window open",
                    systemImage: "macwindow.badge.plus",
                    detail: "Open a \(tile.app.title) window, then try again."
                ) {
                    retryButton
                }
            case let .failed(message):
                emptyState(
                    "Can't show this window",
                    systemImage: "exclamationmark.triangle",
                    detail: message
                ) {
                    HStack {
                        if tile.windowChoices.count > 1 {
                            windowMenu
                                .fixedSize()
                        }
                        retryButton
                    }
                }
            }
        }

        @ViewBuilder
        private var livePicture: some View {
            if let image = frames?.images[tile.id] {
                Button {
                    liveWindows.bringToFront(tileID: tile.id)
                } label: {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Bring \(tile.app.title) to the front")
                .accessibilityLabel("Live picture of \(tile.app.title). Brings it to the front.")
            } else {
                WaitingForFrame(retry: { liveWindows.retry(tileID: tile.id) })
                    .id(tile.window?.id)
            }
        }

        private var retryButton: some View {
            Button("Try Again") {
                liveWindows.retry(tileID: tile.id)
            }
        }

        private var appMenu: some View {
            Menu("Pick App") {
                ForEach(tile.appChoices) { app in
                    Button(appTitle(app)) {
                        liveWindows.pickApp(app, for: tile.id)
                    }
                }
            }
            .fixedSize()
        }

        private func appTitle(_ app: LiveRunningApp) -> String {
            "\(app.name) — \(app.bundleID ?? "process \(app.pid)")"
        }

        private func emptyState(
            _ title: String,
            systemImage: String,
            detail: String,
            @ViewBuilder actions: () -> some View
        ) -> some View {
            let buttons = actions()
            return ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: {
                Text(detail)
            } actions: {
                buttons
            }
            .controlSize(.small)
        }
    }

    /// A stream started but no frame came yet. After a few seconds it stops
    /// spinning and offers Try Again instead.
    private struct WaitingForFrame: View {
        let retry: () -> Void
        @State private var waitedTooLong = false

        var body: some View {
            Group {
                if waitedTooLong {
                    ContentUnavailableView {
                        Label("No picture yet", systemImage: "hourglass")
                    } description: {
                        Text("The window hasn't drawn anything since the capture started.")
                    } actions: {
                        Button("Try Again", action: retry)
                    }
                    .controlSize(.small)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .task {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled {
                    waitedTooLong = true
                }
            }
        }
    }
#endif
