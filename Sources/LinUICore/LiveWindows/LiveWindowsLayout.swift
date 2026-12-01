import Foundation

/// How the Live windows panel and its tiles are laid out, remembered across
/// launches in `UserDefaults` (`LiveWindowsSettings.layout`). Everything is
/// keyed by watched app id.
public struct LiveWindowsLayout: Equatable, Sendable, Codable {
    public static let defaultPanelWidth = 360.0
    public static let minimumPanelWidth = 260.0
    public static let maximumPanelWidth = 1200.0
    public static let defaultOverlayOpacity = 1.0
    public static let minimumOverlayOpacity = 0.3

    /// The panel's width in points.
    public var panelWidth: Double
    /// Relative heights of the expanded tiles; 1 when missing.
    public var tileWeights: [String: Double]
    /// `.fit` when missing.
    public var zooms: [String: LiveZoom]
    /// Apps hidden from the panel (header chip, View menu). Not captured.
    public var hidden: Set<String>
    /// Tiles showing only their header. Not captured.
    public var collapsed: Set<String>
    /// Apps shown in a floating overlay instead of the panel.
    public var poppedOut: Set<String>
    /// Overlay opacity, `minimumOverlayOpacity` to 1; 1 when missing.
    public var overlayOpacity: [String: Double]

    public init(
        panelWidth: Double = defaultPanelWidth,
        tileWeights: [String: Double] = [:],
        zooms: [String: LiveZoom] = [:],
        hidden: Set<String> = [],
        collapsed: Set<String> = [],
        poppedOut: Set<String> = [],
        overlayOpacity: [String: Double] = [:]
    ) {
        self.panelWidth = Self.clampedPanelWidth(panelWidth)
        self.tileWeights = tileWeights
        self.zooms = zooms
        self.hidden = hidden
        self.collapsed = collapsed
        self.poppedOut = poppedOut
        self.overlayOpacity = overlayOpacity
    }

    /// Reads what is there and defaults the rest, so a layout saved by an
    /// older or newer LinUI still loads.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            panelWidth: container.decodeIfPresent(Double.self, forKey: .panelWidth) ?? Self.defaultPanelWidth,
            tileWeights: container.decodeIfPresent([String: Double].self, forKey: .tileWeights) ?? [:],
            zooms: container.decodeIfPresent([String: LiveZoom].self, forKey: .zooms) ?? [:],
            hidden: container.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? [],
            collapsed: container.decodeIfPresent(Set<String>.self, forKey: .collapsed) ?? [],
            poppedOut: container.decodeIfPresent(Set<String>.self, forKey: .poppedOut) ?? [],
            overlayOpacity: container.decodeIfPresent([String: Double].self, forKey: .overlayOpacity) ?? [:]
        )
    }

    public static func clampedPanelWidth(_ width: Double) -> Double {
        guard width.isFinite else {
            return defaultPanelWidth
        }
        return min(max(width, minimumPanelWidth), maximumPanelWidth)
    }

    public static func clampedOpacity(_ opacity: Double) -> Double {
        guard opacity.isFinite else {
            return defaultOverlayOpacity
        }
        return min(max(opacity, minimumOverlayOpacity), 1)
    }

    public func zoom(for id: String) -> LiveZoom {
        zooms[id] ?? .fit
    }

    public func weight(for id: String) -> Double {
        tileWeights[id] ?? 1
    }

    public func opacity(for id: String) -> Double {
        overlayOpacity[id] ?? Self.defaultOverlayOpacity
    }

    /// Drops everything kept for an app that is no longer watched.
    public mutating func forget(_ id: String) {
        tileWeights[id] = nil
        zooms[id] = nil
        hidden.remove(id)
        collapsed.remove(id)
        poppedOut.remove(id)
        overlayOpacity[id] = nil
    }
}

/// How the expanded tiles share the panel's height, and what dragging the
/// splitter between two of them does. Free of SwiftUI, so it is tested on Linux.
public enum LiveTileSplit {
    /// The smallest a tile gets while its neighbour is dragged.
    public static let minimumHeight = 80.0

    /// Each tile's height for `total` points shared by `weights`.
    public static func heights(weights: [Double], total: Double) -> [Double] {
        guard !weights.isEmpty else {
            return []
        }
        let usable = weights.map { $0.isFinite && $0 > 0 ? $0 : 1 }
        let sum = usable.reduce(0, +)
        let space = max(total, 0)
        return usable.map { space * $0 / sum }
    }

    /// The weights after the splitter below tile `index` moved by `delta`
    /// points from where the drag started (`startHeights`). Only that tile
    /// and the next one change; neither gets smaller than `minimumHeight`
    /// when there is room for it. The weights sum to the tile count.
    public static func dragged(
        startHeights: [Double],
        splitterBelow index: Int,
        by delta: Double,
        minimum: Double = minimumHeight
    ) -> [Double] {
        guard startHeights.indices.contains(index), startHeights.indices.contains(index + 1) else {
            return normalized(startHeights)
        }
        var heights = startHeights
        let pair = heights[index] + heights[index + 1]
        let floor = min(minimum, pair / 2)
        let upper = min(max(heights[index] + delta, floor), pair - floor)
        heights[index] = upper
        heights[index + 1] = pair - upper
        return normalized(heights)
    }

    private static func normalized(_ heights: [Double]) -> [Double] {
        let sum = heights.reduce(0, +)
        guard sum > 0 else {
            return heights.map { _ in 1 }
        }
        return heights.map { $0 * Double(heights.count) / sum }
    }
}
