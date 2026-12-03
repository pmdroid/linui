#if os(macOS)
    import LinUICore
    import LinUIFeatures
    import SwiftUI

    /// Frame path measurements in the Live Input Diagnostics panel
    /// (PAS-3223): the panel's own capture and every running Live windows
    /// stream, refreshed once a second. Switch on "Capture as before
    /// PAS-3223" under Settings › Experimental and press Try Again on a tile
    /// to compare the old CPU path with the Metal one.
    struct LiveFrameStatsView: View {
        let probe: LiveWindowFrames
        let probeID: String
        let app: LiveWindowFrames

        var body: some View {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Frames")
                        .font(.caption.weight(.semibold))
                    ForEach(lines, id: \.self) { line in
                        Text(line)
                            .textSelection(.enabled)
                    }
                    if lines.isEmpty {
                        Text("No capture running.")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption.monospaced())
                .lineLimit(1)
            }
        }

        private var lines: [String] {
            var lines: [String] = []
            if let stats = probe.stats[probeID] {
                lines.append("This panel · \(stats.summary)")
            }
            for (tileID, stats) in app.stats.sorted(by: { $0.key < $1.key }) {
                lines.append("\(tileID) · \(stats.summary)")
            }
            return lines
        }
    }
#endif
