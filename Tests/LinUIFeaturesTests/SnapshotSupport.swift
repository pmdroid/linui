import AppKit
import Foundation
@testable import LinUICore
import SwiftUI
import Testing

/// Renders a view in an offscreen window with a Light or Dark system
/// appearance and writes it as a PNG to `LINUI_SNAPSHOT_DIR` (CI uploads
/// that folder) or a temporary folder.
@MainActor
enum Snapshot {
    static func render(_ view: some View, appearance: ThemeAppearance, name: String) throws -> RenderedImage {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: AnyView(view))
        let size = host.fittingSize
        try #require(size.width > 0 && size.height > 0)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        defer { window.close() }

        let cached = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: cached)
        // The cached pixels are the sRGB values SwiftUI drew. Tag the rep as
        // sRGB so the PNGs carry that profile.
        let rep = try #require(cached.retagging(with: .sRGB))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: directory().appendingPathComponent("\(name).png"))
        return RenderedImage(rep: rep, pointWidth: size.width)
    }

    private static func directory() throws -> URL {
        let path = ProcessInfo.processInfo.environment["LINUI_SNAPSHOT_DIR"]
        let url = path.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("linui-snapshots")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

@MainActor
struct RenderedImage {
    var rep: NSBitmapImageRep
    var pointWidth: CGFloat

    /// The sRGB color at a point, scaled to pixels, from the raw samples.
    /// `colorAt(x:y:)` isn't used: it builds the color from the rep's
    /// calibrated (gamma 1.8 Generic RGB) color space name rather than its
    /// sRGB profile, so converting it to sRGB lightened every dark pixel on
    /// CI (#18191D read as #202127) while the PNG held #18191D.
    func color(atPoint point: CGPoint) -> SyntaxColor? {
        let scale = CGFloat(rep.pixelsWide) / pointWidth
        let pixelX = Int(point.x * scale)
        let pixelY = Int(point.y * scale)
        guard rep.samplesPerPixel >= 3, pixelX < rep.pixelsWide, pixelY < rep.pixelsHigh else {
            return nil
        }
        var samples = [Int](repeating: 0, count: rep.samplesPerPixel)
        samples.withUnsafeMutableBufferPointer { buffer in
            if let base = buffer.baseAddress {
                rep.getPixel(base, atX: pixelX, y: pixelY)
            }
        }
        let first = rep.bitmapFormat.contains(.alphaFirst) && rep.hasAlpha ? 1 : 0
        let maximum = Double((1 << rep.bitsPerSample) - 1)
        return SyntaxColor(
            red: Double(samples[first]) / maximum,
            green: Double(samples[first + 1]) / maximum,
            blue: Double(samples[first + 2]) / maximum
        )
    }
}
