#if os(macOS)
    import LinUICore
    import SwiftUI

    /// The collapsible trailing panel with live pictures of the watched apps'
    /// windows (Settings › Experimental). A click in a picture starts
    /// interacting with the window (with Accessibility), or brings the app
    /// to the front (without). The header shows or hides each app; the
    /// splitters between tiles share the height, and the one on the leading
    /// edge sets the width.
    ///
    /// Its appearance and the collapse button tell `LiveWindowsController`
    /// when to capture; collapsed or closed, every stream but a visible
    /// overlay's is stopped.
    struct LiveWindowsPanel: View {
        let liveWindows: LiveWindowsController

        var body: some View {
            Group {
                if liveWindows.isPanelExpanded {
                    expanded
                        .frame(width: CGFloat(liveWindows.layout.panelWidth))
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
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Live windows")
                        .font(.headline)
                        .lineLimit(1)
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
                    .help("Collapse the panel. Capture stops until you open it again; overlays keep theirs.")
                    .accessibilityLabel("Collapse Live windows")
                }
                if liveWindows.permission == .granted, !liveWindows.watchedApps.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(liveWindows.tiles) { tile in
                                LiveAppChip(tile: tile, liveWindows: liveWindows)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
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
            } else if visibleTiles.isEmpty {
                ContentUnavailableView {
                    Label("Every app is hidden", systemImage: "eye.slash")
                } description: {
                    Text("Show one with the buttons above or from the View menu.")
                }
            } else {
                GeometryReader { proxy in
                    LiveTileStack(
                        tiles: visibleTiles,
                        liveWindows: liveWindows,
                        height: Double(proxy.size.height)
                    )
                }
            }
        }

        private var visibleTiles: [LiveWindowTile] {
            liveWindows.tiles.filter { !liveWindows.isHidden($0.id) }
        }
    }

    /// The visible tiles, top to bottom. Collapsed and popped-out tiles take
    /// a header's height; the others share the rest by their weights, with a
    /// draggable splitter below each but the last of them.
    private struct LiveTileStack: View {
        let tiles: [LiveWindowTile]
        let liveWindows: LiveWindowsController
        let height: Double
        /// Heights of the expanded tiles when a splitter drag started.
        @State private var dragStart: [Double]?

        private var expandedIDs: [String] {
            tiles.map(\.id).filter { id in
                !liveWindows.layout.collapsed.contains(id) && !liveWindows.isPoppedOut(id)
            }
        }

        private var expandedHeights: [Double] {
            let compact = Double(tiles.count - expandedIDs.count) * Double(LiveWindowsMetrics.headerHeight)
            let splitters = Double(max(tiles.count - 1, 0)) * Double(LiveWindowsMetrics.splitterThickness)
            return LiveTileSplit.heights(
                weights: expandedIDs.map { liveWindows.layout.weight(for: $0) },
                total: height - compact - splitters
            )
        }

        var body: some View {
            let heights = expandedHeights
            let expanded = expandedIDs
            VStack(spacing: 0) {
                ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                    let slot = expanded.firstIndex(of: tile.id)
                    LiveWindowTileView(tile: tile, liveWindows: liveWindows)
                        .frame(height: tileHeight(slot, heights: heights))
                    if index < tiles.count - 1 {
                        splitter(below: slot, expanded: expanded, heights: heights)
                    }
                }
                Spacer(minLength: 0)
            }
        }

        private func tileHeight(_ slot: Int?, heights: [Double]) -> CGFloat {
            guard let slot, heights.indices.contains(slot) else {
                return LiveWindowsMetrics.headerHeight
            }
            return max(CGFloat(heights[slot]), LiveWindowsMetrics.headerHeight)
        }

        /// Drags only between this expanded tile and the next expanded one.
        @ViewBuilder
        private func splitter(below slot: Int?, expanded: [String], heights: [Double]) -> some View {
            if let slot, slot + 1 < expanded.count {
                LiveSplitter(axis: .vertical) { translation in
                    let start = dragStart ?? heights
                    dragStart = start
                    let weights = LiveTileSplit.dragged(
                        startHeights: start,
                        splitterBelow: slot,
                        by: translation
                    )
                    liveWindows.setTileWeights(
                        Dictionary(uniqueKeysWithValues: zip(expanded, weights)),
                        save: false
                    )
                } onEnd: {
                    dragStart = nil
                    liveWindows.saveLayout()
                }
            } else {
                Divider()
                    .frame(height: LiveWindowsMetrics.splitterThickness)
            }
        }
    }

    /// A header button per watched app: shows or hides it. The dot is green
    /// while it is live.
    private struct LiveAppChip: View {
        let tile: LiveWindowTile
        let liveWindows: LiveWindowsController

        private var isHidden: Bool {
            liveWindows.isHidden(tile.id)
        }

        var body: some View {
            Button {
                liveWindows.setHidden(!isHidden, tileID: tile.id)
            } label: {
                HStack(spacing: 5) {
                    LiveDot(isLive: tile.status == .live && !isHidden)
                    Text(tile.app.title)
                        .lineLimit(1)
                    if liveWindows.isPoppedOut(tile.id) {
                        Image(systemName: "macwindow")
                            .imageScale(.small)
                    }
                }
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(isHidden ? Color.secondary : Color.primary)
                .background(isHidden ? Color.clear : Color.secondary.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.3)))
            }
            .buttonStyle(.plain)
            .help(isHidden ? "Show \(tile.app.title)" : "Hide \(tile.app.title)")
            .accessibilityLabel(isHidden ? "Show \(tile.app.title)" : "Hide \(tile.app.title)")
        }
    }

    /// A thin draggable bar: between tiles (`.vertical` drags up and down)
    /// or on the panel's leading edge (`.horizontal`). Reports the drag's
    /// translation along its axis from where it started.
    struct LiveSplitter: View {
        let axis: Axis
        let onDrag: (Double) -> Void
        let onEnd: () -> Void

        init(axis: Axis, onDrag: @escaping (Double) -> Void, onEnd: @escaping () -> Void) {
            self.axis = axis
            self.onDrag = onDrag
            self.onEnd = onEnd
        }

        var body: some View {
            ZStack {
                Color.clear
                Divider()
            }
            .frame(
                width: axis == .horizontal ? LiveWindowsMetrics.splitterThickness : nil,
                height: axis == .vertical ? LiveWindowsMetrics.splitterThickness : nil
            )
            .contentShape(Rectangle())
            .onHover { inside in
                let cursor = axis == .vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight
                if inside {
                    cursor.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        onDrag(Double(axis == .vertical ? value.translation.height : value.translation.width))
                    }
                    .onEnded { _ in
                        onEnd()
                    }
            )
            .accessibilityHidden(true)
        }
    }
#endif
