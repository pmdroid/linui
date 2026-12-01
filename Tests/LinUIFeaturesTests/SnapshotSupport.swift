import AppKit
import Foundation
import LinUICore
import SwiftUI
import Testing

/// Resolves SwiftUI colors to sRGB.
@MainActor
enum Resolve {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)

    /// Through SwiftUI's environment, as a view with that color scheme draws it.
    static func environment(_ color: Color, _ appearance: ThemeAppearance) throws -> ThemeColor {
        var environment = EnvironmentValues()
        environment.colorScheme = appearance == .dark ? .dark : .light
        let cgColor = color.resolve(in: environment).cgColor
        let space = try #require(srgb)
        let converted = try #require(cgColor.converted(to: space, intent: .defaultIntent, options: nil))
        let parts = try #require(converted.components)
        try #require(parts.count == 4)
        return ThemeColor(
            SyntaxColor(red: Double(parts[0]), green: Double(parts[1]), blue: Double(parts[2])),
            opacity: Double(parts[3])
        )
    }

    /// Through AppKit, as a window with that system appearance draws it.
    static func appKit(_ color: Color, _ appearance: ThemeAppearance) throws -> ThemeColor {
        let named = try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua))
        var resolved: NSColor?
        named.performAsCurrentDrawingAppearance {
            resolved = NSColor(color).usingColorSpace(.sRGB)
        }
        let nsColor = try #require(resolved)
        return ThemeColor(
            SyntaxColor(
                red: Double(nsColor.redComponent),
                green: Double(nsColor.greenComponent),
                blue: Double(nsColor.blueComponent)
            ),
            opacity: Double(nsColor.alphaComponent)
        )
    }

    /// Within about 3/255 per channel, enough for color management.
    static func matches(_ actual: SyntaxColor?, _ expected: SyntaxColor) -> Bool {
        guard let actual else {
            return false
        }
        let tolerance = 0.015
        return abs(actual.red - expected.red) < tolerance
            && abs(actual.green - expected.green) < tolerance
            && abs(actual.blue - expected.blue) < tolerance
    }
}

/// Renders a view in an offscreen window with a Light or Dark system
/// appearance and writes it as a PNG to `LINUI_SNAPSHOT_DIR` (CI uploads
/// that folder) or a temporary folder.
@MainActor
enum Snapshot {
    /// - Parameters:
    ///   - appearance: the window's appearance. Nil gives the window none,
    ///     so it inherits `NSApp.appearance` like LinUI's windows do.
    ///   - prepare: runs on the laid-out hosting view before it is drawn,
    ///     for example to scroll it.
    static func render(
        _ view: some View,
        appearance: ThemeAppearance?,
        name: String,
        prepare: (NSView) throws -> Void = { _ in }
    ) throws -> RenderedImage {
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
        window.appearance = appearance.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        defer { window.close() }
        try prepare(host)
        host.layoutSubtreeIfNeeded()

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

    /// The median WCAG luminance of a 16 × 16 grid of points in `area`
    /// (points; the whole image when nil): near 1 for a view drawn Light,
    /// near 0 for Dark, whatever text sits on it.
    func medianLuminance(in area: CGRect? = nil) -> Double {
        let steps = 16
        let pointHeight = pointWidth * CGFloat(rep.pixelsHigh) / CGFloat(rep.pixelsWide)
        let area = area ?? CGRect(x: 0, y: 0, width: pointWidth, height: pointHeight)
        var values: [Double] = []
        for row in 0 ..< steps {
            for column in 0 ..< steps {
                let point = CGPoint(
                    x: area.minX + (CGFloat(column) + 0.5) * area.width / CGFloat(steps),
                    y: area.minY + (CGFloat(row) + 0.5) * area.height / CGFloat(steps)
                )
                if let color = color(atPoint: point) {
                    values.append(color.luminance)
                }
            }
        }
        guard !values.isEmpty else {
            return .nan
        }
        return values.sorted()[values.count / 2]
    }
}
