#if os(macOS)
    import LinUICore
    import SwiftUI

    /// One watched app in the Live windows panel: a header with its zoom,
    /// pop-out and hide buttons, then its live picture, or only the header
    /// while it is collapsed or popped out into an overlay.
    struct LiveWindowTileView: View {
        let tile: LiveWindowTile
        let liveWindows: LiveWindowsController

        private var isCollapsed: Bool {
            liveWindows.layout.collapsed.contains(tile.id)
        }

        private var isPoppedOut: Bool {
            liveWindows.isPoppedOut(tile.id)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                header
                if !isCollapsed, !isPoppedOut {
                    LiveWindowStreamView(tile: tile, liveWindows: liveWindows)
                    if tile.status == .live {
                        LiveInteractionFooter(tile: tile, liveWindows: liveWindows)
                    }
                }
            }
        }

        private var header: some View {
            HStack(spacing: 6) {
                Button {
                    liveWindows.setCollapsed(!isCollapsed, tileID: tile.id)
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .frame(width: 12)
                }
                .buttonStyle(.borderless)
                .disabled(isPoppedOut)
                .help(isCollapsed ? "Expand \(tile.app.title)" :
                    "Collapse \(tile.app.title). Its capture stops.")
                .accessibilityLabel(isCollapsed ? "Expand \(tile.app.title)" : "Collapse \(tile.app.title)")
                Text(tile.app.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
                if let title = tile.window?.title, !title.isEmpty {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if isPoppedOut {
                    Text("In overlay")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Snap Back") {
                        liveWindows.snapBack(tileID: tile.id)
                    }
                    .controlSize(.small)
                    .help("Put \(tile.app.title) back into the panel")
                } else {
                    if tile.windowChoices.count > 1 {
                        LiveWindowMenu(tile: tile, liveWindows: liveWindows)
                            .controlSize(.small)
                            .fixedSize()
                    }
                    if !isCollapsed {
                        LiveZoomControls(tileID: tile.id, liveWindows: liveWindows)
                    }
                    Button {
                        liveWindows.popOut(tileID: tile.id)
                    } label: {
                        Image(systemName: "rectangle.portrait.on.rectangle.portrait")
                    }
                    .buttonStyle(.borderless)
                    .help("Pop \(tile.app.title) out into a floating window")
                    .accessibilityLabel("Pop out \(tile.app.title)")
                }
                Button {
                    liveWindows.setHidden(true, tileID: tile.id)
                } label: {
                    Image(systemName: "eye.slash")
                }
                .buttonStyle(.borderless)
                .help("Hide \(tile.app.title). Show it again from the panel header or the View menu.")
                .accessibilityLabel("Hide \(tile.app.title)")
                LiveDot(isLive: tile.status == .live)
            }
            .padding(.horizontal, 10)
            .frame(height: LiveWindowsMetrics.headerHeight)
        }
    }

    /// Fit, 100 %, − and + for a picture. Pinch on the picture zooms too.
    struct LiveZoomControls: View {
        let tileID: String
        let liveWindows: LiveWindowsController

        private var zoom: LiveZoom {
            liveWindows.layout.zoom(for: tileID)
        }

        var body: some View {
            HStack(spacing: 2) {
                zoomButton("Fit", selected: zoom == .fit, help: "Fit the whole window") {
                    liveWindows.setZoom(.fit, tileID: tileID)
                }
                zoomButton("100%", selected: zoom == .actualSize, help: "Actual size: one point per point") {
                    liveWindows.setZoom(.actualSize, tileID: tileID)
                }
                Button {
                    liveWindows.zoomOut(tileID: tileID)
                } label: {
                    Image(systemName: "minus")
                }
                .help("Zoom out")
                .accessibilityLabel("Zoom out")
                Button {
                    liveWindows.zoomIn(tileID: tileID)
                } label: {
                    Image(systemName: "plus")
                }
                .help("Zoom in")
                .accessibilityLabel("Zoom in")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .fixedSize()
        }

        private func zoomButton(
            _ title: String,
            selected: Bool,
            help: String,
            action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                Text(title)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        selected ? Color.accentColor.opacity(0.18) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4)
                    )
            }
            .help(help)
        }
    }

    /// Green while live.
    struct LiveDot: View {
        let isLive: Bool

        var body: some View {
            Circle()
                .fill(isLive ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 7, height: 7)
                .accessibilityLabel(isLive ? "Live" : "Not live")
        }
    }

    /// The window picker: the app's windows, on screen first.
    struct LiveWindowMenu: View {
        let tile: LiveWindowTile
        let liveWindows: LiveWindowsController

        var body: some View {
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
    }

    /// Why a tile shows no picture and what to do about it.
    struct LiveTileEmptyState: View {
        let tile: LiveWindowTile
        let liveWindows: LiveWindowsController

        var body: some View {
            switch tile.status {
            case .live:
                EmptyView()
            case .paused:
                emptyState(
                    "Paused",
                    systemImage: "pause.circle",
                    detail: liveWindows.isPoppedOut(tile.id)
                        ? "Capture resumes when the overlay is visible."
                        : "Capture resumes when LinUI is active."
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
                    LiveWindowMenu(tile: tile, liveWindows: liveWindows)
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
                            LiveWindowMenu(tile: tile, liveWindows: liveWindows)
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
                            LiveWindowMenu(tile: tile, liveWindows: liveWindows)
                                .fixedSize()
                        }
                        retryButton
                    }
                }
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
#endif
