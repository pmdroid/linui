#if os(macOS)
    import LinUICore
    import SwiftUI

    /// The collapsible trailing panel with live pictures of the watched apps'
    /// windows (Settings › Experimental). View-only: a click brings the app to
    /// the front, and nothing is sent to the captured window.
    ///
    /// Its appearance and the collapse button tell `LiveWindowsController`
    /// when to capture; collapsed or closed, every stream is stopped.
    struct LiveWindowsPanel: View {
        let liveWindows: LiveWindowsController

        var body: some View {
            Group {
                if liveWindows.isPanelExpanded {
                    expanded
                        .frame(width: 360)
                } else {
                    collapsed
                }
            }
            .frame(maxHeight: .infinity)
            .background(LinUITheme.window)
            .onAppear {
                liveWindows.panelDidAppear()
            }
            .onDisappear {
                liveWindows.panelDidDisappear()
            }
        }

        private var expanded: some View {
            VStack(spacing: 0) {
                header
                Divider()
                content
            }
        }

        private var header: some View {
            HStack(spacing: 8) {
                Text("Live windows")
                    .font(.headline)
                Text("EXPERIMENTAL")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(Color.accentColor)
                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                Spacer()
                Button {
                    liveWindows.setPanelExpanded(false)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.borderless)
                .help("Collapse the panel. Capture stops until you open it again.")
                .accessibilityLabel("Collapse Live windows")
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
        }

        private var collapsed: some View {
            VStack {
                Button {
                    liveWindows.setPanelExpanded(true)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .help("Show live windows")
                .accessibilityLabel("Show Live windows")
                .frame(height: 44)
                Image(systemName: "macwindow.on.rectangle")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(width: 32)
        }

        @ViewBuilder
        private var content: some View {
            if liveWindows.permission != .granted {
                ScrollView {
                    LiveWindowsPermissionView(liveWindows: liveWindows)
                        .padding(16)
                }
            } else if liveWindows.tiles.isEmpty {
                ContentUnavailableView {
                    Label("No apps watched", systemImage: "macwindow")
                } description: {
                    Text("Add apps in Settings › Experimental.")
                } actions: {
                    SettingsLink {
                        Text("Open Settings…")
                    }
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(liveWindows.tiles) { tile in
                        if tile.id != liveWindows.tiles.first?.id {
                            Divider()
                        }
                        LiveWindowTileView(tile: tile, liveWindows: liveWindows)
                    }
                }
            }
        }
    }
#endif
