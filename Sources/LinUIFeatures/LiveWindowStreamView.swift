#if os(macOS)
    import LinUICore
    import SwiftUI

    /// What the app lays over a live picture to take clicks, scrolls, pinches
    /// and keys (an AppKit view in `Sources/LinUI`). Without one in the
    /// environment, a click brings the app to the front.
    public struct LiveInputLayer: Sendable {
        public struct Context {
            public let tileID: String
            /// Where the picture is drawn: the same geometry maps the events.
            public let geometry: LiveStreamGeometry
            public let liveWindows: LiveWindowsController

            public init(tileID: String, geometry: LiveStreamGeometry, liveWindows: LiveWindowsController) {
                self.tileID = tileID
                self.geometry = geometry
                self.liveWindows = liveWindows
            }
        }

        let make: @MainActor @Sendable (Context) -> AnyView

        let copyDiagnostics: (@MainActor @Sendable (String) -> Void)?

        public init(
            copyDiagnostics: (@MainActor @Sendable (String) -> Void)? = nil,
            _ make: @escaping @MainActor @Sendable (Context) -> AnyView
        ) {
            self.copyDiagnostics = copyDiagnostics
            self.make = make
        }
    }

    /// What the app draws Metal-path frames with (a Metal view in
    /// `Sources/LinUI`, PAS-3223). It is handed the tile and subscribes to
    /// its frames itself. Without one, the picture is a `CGImage` snapshot.
    public struct LivePictureLayer: Sendable {
        let make: @MainActor @Sendable (_ tileID: String, _ frames: LiveWindowFrames) -> AnyView

        public init(_ make: @escaping @MainActor @Sendable (_ tileID: String, _ frames: LiveWindowFrames)
            -> AnyView)
        {
            self.make = make
        }
    }

    public extension EnvironmentValues {
        @Entry var liveInputLayer: LiveInputLayer?
        @Entry var livePictureLayer: LivePictureLayer?
    }

    /// A watched app's live picture at its zoom, or why there is none. Used
    /// by the panel's tiles and by overlays. The stream's resolution follows
    /// this view's size once it settles.
    struct LiveWindowStreamView: View {
        let tile: LiveWindowTile
        let liveWindows: LiveWindowsController
        @Environment(LiveWindowFrames.self) private var frames: LiveWindowFrames?
        @Environment(\.liveInputLayer) private var inputLayer
        @Environment(\.livePictureLayer) private var pictureLayer
        @Environment(\.displayScale) private var displayScale

        var body: some View {
            GeometryReader { proxy in
                sized(proxy.size)
            }
        }

        private func sized(_ size: CGSize) -> some View {
            content(size)
                .frame(width: size.width, height: size.height)
                .clipped()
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

        @ViewBuilder
        private func content(_ size: CGSize) -> some View {
            if tile.status == .live {
                if let frames, let imageSize = frames.frameSizes[tile.id] {
                    livePicture(frames, imageSize: imageSize, size: size)
                } else {
                    WaitingForFrame(retry: { liveWindows.retry(tileID: tile.id) })
                        .id(tile.window?.id)
                }
            } else {
                LiveTileEmptyState(tile: tile, liveWindows: liveWindows)
            }
        }

        private func makeGeometry(
            _ frames: LiveWindowFrames,
            imageSize: CGSize,
            size: CGSize
        ) -> LiveStreamGeometry {
            let windowSize = CGSize(width: tile.window?.width ?? 0, height: tile.window?.height ?? 0)
            return LiveStreamGeometry(
                viewSize: size,
                windowSize: windowSize,
                imageSize: imageSize,
                frameContentRect: frames.contentRect(for: tile.id, windowSize: windowSize),
                zoom: liveWindows.layout.zoom(for: tile.id),
                pan: liveWindows.pans[tile.id] ?? .zero
            )
        }

        private func livePicture(_ frames: LiveWindowFrames, imageSize: CGSize, size: CGSize) -> some View {
            let geometry = makeGeometry(frames, imageSize: imageSize, size: size)
            let rect = geometry.imageRect
            let interacting = liveWindows.interactingTileID == tile.id
            return ZStack {
                picture(frames)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .accessibilityLabel("Live picture of \(tile.app.title)")
                inputSurface(geometry)
                    .frame(width: size.width, height: size.height)
                if liveWindows.accessibilityPromptTileID == tile.id {
                    LiveAccessibilityPrompt(appTitle: tile.app.title, liveWindows: liveWindows)
                        .padding(12)
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay {
                if interacting {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        }

        /// The legacy CPU path's `CGImage` (observed per frame, as before
        /// PAS-3223), else the Metal view, else a snapshot.
        @ViewBuilder
        private func picture(_ frames: LiveWindowFrames) -> some View {
            if let image = frames.images[tile.id] {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .interpolation(.high)
            } else if let pictureLayer {
                pictureLayer.make(tile.id, frames)
            } else if let image = frames.snapshot(for: tile.id) {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .interpolation(.high)
            }
        }

        @ViewBuilder
        private func inputSurface(_ geometry: LiveStreamGeometry) -> some View {
            if let inputLayer {
                inputLayer.make(LiveInputLayer.Context(
                    tileID: tile.id,
                    geometry: geometry,
                    liveWindows: liveWindows
                ))
            } else {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        liveWindows.bringToFront(tileID: tile.id)
                    }
                    .help("Bring \(tile.app.title) to the front")
            }
        }
    }

    /// One line under a live picture: interacting, how to start, or why it
    /// is view-only.
    struct LiveInteractionFooter: View {
        let tile: LiveWindowTile
        let liveWindows: LiveWindowsController
        @Environment(\.liveInputLayer) private var inputLayer

        @AppStorage(LiveInputTrace.showDiagnosticsKey) private var showDiagnostics = false

        var body: some View {
            HStack(spacing: 4) {
                if liveWindows.interactingTileID == tile.id {
                    Text("Interacting")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                    if showDiagnostics {
                        diagnostics
                    } else if let notice = LiveInputTrace.shared.undelivered[tile.id] {
                        Text("· \(notice)")
                            .foregroundStyle(.orange)
                            .help("The click or scroll was not sent. Turn on Show input diagnostics "
                                + "in Settings › Experimental for the full trace.")
                    } else {
                        Text("· typing goes to \(tile.app.title) · Esc to release")
                            .foregroundStyle(.secondary)
                    }
                } else if inputLayer == nil {
                    Text("Click to bring \(tile.app.title) to the front")
                        .foregroundStyle(.secondary)
                } else if liveWindows.inputPermission == .denied {
                    Text("View-only · a click brings \(tile.app.title) forward")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Allow Interaction…") {
                        liveWindows.showAccessibilityPrompt(tileID: tile.id)
                    }
                    .buttonStyle(.link)
                } else {
                    Text("Click to interact · Esc releases · scroll to pan when zoomed")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: LiveWindowsMetrics.footerHeight)
        }

        @ViewBuilder
        private var diagnostics: some View {
            let trace = LiveInputTrace.shared
            if let entry = trace.entries.last(where: { $0.tileID == tile.id }) {
                Text(entry.summary)
                    .padding(.horizontal, 4)
                    .background(.quaternary, in: Capsule())
                    .help(entry.line)
                if let copy = inputLayer?.copyDiagnostics {
                    Button {
                        copy(trace.export)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Copy input diagnostics")
                    .help("Copy the last 200 pointer trace entries")
                }
            }
        }
    }

    /// Why interacting needs Accessibility, shown over the picture after the
    /// first click. Nothing asks macOS until Allow is pressed.
    struct LiveAccessibilityPrompt: View {
        let appTitle: String
        let liveWindows: LiveWindowsController
        @Environment(\.openURL) private var openURL

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Label("Click and type in \(appTitle)?", systemImage: "hand.tap")
                    .font(.headline)
                Text(LiveWindowsCopy.accessibilityReason(appTitle))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Allow…") {
                        liveWindows.requestAccessibility()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Open System Settings") {
                        liveWindows.dismissAccessibilityPrompt()
                        openURL(LiveWindowsCopy.accessibilitySettingsURL)
                    }
                    Spacer(minLength: 0)
                    Button("Not Now") {
                        liveWindows.dismissAccessibilityPrompt()
                    }
                }
                .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .shadow(radius: 6)
        }
    }

    enum LiveWindowsMetrics {
        static let headerHeight: CGFloat = 32
        static let footerHeight: CGFloat = 24
        /// The splitter between two tiles.
        static let splitterThickness: CGFloat = 7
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
