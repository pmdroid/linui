#if os(macOS)
    import CoreGraphics
    import LinUICore
    import Observation
    import SwiftUI

    /// The latest frame of each live window stream, by watched app id. The
    /// capture backend writes it, the Live windows panel draws it. Frames are
    /// only kept in memory, one per stream.
    @MainActor
    @Observable
    public final class LiveWindowFrames {
        public private(set) var images: [String: CGImage] = [:]
        /// Streams running now. Frames that arrive after their stream stopped
        /// are dropped.
        @ObservationIgnored private var active: Set<String> = []

        public init() {}

        /// A stream for the tile started.
        public func begin(_ tileID: String) {
            active.insert(tileID)
        }

        public func show(_ image: CGImage, for tileID: String) {
            guard active.contains(tileID) else {
                return
            }
            images[tileID] = image
        }

        /// The tile's stream stopped: drops its frame.
        public func end(_ tileID: String) {
            active.remove(tileID)
            images[tileID] = nil
        }
    }

    /// Shows the Live windows panel beside the content when Settings ›
    /// Experimental › Live windows is on. The bar between them sets the
    /// panel's width.
    struct LiveWindowsColumn: ViewModifier {
        @Environment(LiveWindowsController.self) private var liveWindows: LiveWindowsController?
        /// The panel's width when the drag started.
        @State private var dragStartWidth: Double?

        func body(content: Content) -> some View {
            HStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let liveWindows, liveWindows.showsPanel {
                    if liveWindows.isPanelExpanded {
                        widthSplitter(liveWindows)
                    } else {
                        Divider()
                    }
                    LiveWindowsPanel(liveWindows: liveWindows)
                }
            }
        }

        private func widthSplitter(_ liveWindows: LiveWindowsController) -> some View {
            LiveSplitter(axis: .horizontal) { translation in
                let start = dragStartWidth ?? liveWindows.layout.panelWidth
                dragStartWidth = start
                liveWindows.setPanelWidth(start - translation, save: false)
            } onEnd: {
                dragStartWidth = nil
                liveWindows.saveLayout()
            }
            .help("Drag to resize the Live windows panel")
        }
    }
#endif
