#if os(macOS)
    import LinUICore
    import SwiftUI

    /// The contents of a popped-out picture's floating window (the app puts
    /// it in an always-on-top panel): opacity, zoom and Snap Back above the
    /// live picture, which stays interactive.
    public struct LiveWindowOverlayView: View {
        let tileID: String
        let liveWindows: LiveWindowsController

        public init(tileID: String, liveWindows: LiveWindowsController) {
            self.tileID = tileID
            self.liveWindows = liveWindows
        }

        public var body: some View {
            Group {
                if let tile = liveWindows.tiles.first(where: { $0.id == tileID }) {
                    VStack(spacing: 0) {
                        header(tile)
                        Divider()
                        LiveWindowStreamView(tile: tile, liveWindows: liveWindows)
                        if tile.status == .live {
                            LiveInteractionFooter(tile: tile, liveWindows: liveWindows)
                        }
                        Text("Always on top · hold ⌥ to click through to what's behind")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 6)
                    }
                } else {
                    Color.clear
                }
            }
            .frame(minWidth: 420, minHeight: 240)
            .background(LinUITheme.window)
        }

        private func header(_ tile: LiveWindowTile) -> some View {
            HStack(spacing: 8) {
                LiveDot(isLive: tile.status == .live)
                Text(tile.app.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                LiveZoomControls(tileID: tileID, liveWindows: liveWindows)
                Text("Opacity")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { liveWindows.layout.opacity(for: tileID) },
                        set: { liveWindows.setOverlayOpacity($0, tileID: tileID, save: false) }
                    ),
                    in: LiveWindowsLayout.minimumOverlayOpacity ... 1,
                    onEditingChanged: { editing in
                        if !editing {
                            liveWindows.saveLayout()
                        }
                    }
                )
                .controlSize(.mini)
                .frame(width: 80)
                .accessibilityLabel("Opacity")
                Text("\(Int((liveWindows.layout.opacity(for: tileID) * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
                Button("Snap Back") {
                    liveWindows.snapBack(tileID: tileID)
                }
                .controlSize(.small)
                .help("Put \(tile.app.title) back into the Live windows panel")
            }
            .padding(.horizontal, 10)
            .frame(height: LiveWindowsMetrics.headerHeight + 4)
        }
    }

    /// View › Live Windows Panel, and Show <app> for each watched app, while
    /// Settings › Experimental › Live windows is on.
    public struct LiveWindowsCommands: Commands {
        let liveWindows: LiveWindowsController

        public init(liveWindows: LiveWindowsController) {
            self.liveWindows = liveWindows
        }

        public var body: some Commands {
            CommandGroup(after: .sidebar) {
                LiveWindowsMenuItems(liveWindows: liveWindows)
            }
        }
    }

    private struct LiveWindowsMenuItems: View {
        let liveWindows: LiveWindowsController

        var body: some View {
            if liveWindows.isArmed {
                Divider()
                Toggle("Live Windows Panel", isOn: Binding(
                    get: { liveWindows.isPanelExpanded },
                    set: { liveWindows.setPanelExpanded($0) }
                ))
                ForEach(liveWindows.watchedApps) { app in
                    Toggle("Show \(app.title)", isOn: Binding(
                        get: { !liveWindows.isHidden(app.id) },
                        set: { liveWindows.setHidden(!$0, tileID: app.id) }
                    ))
                }
            }
        }
    }
#endif
