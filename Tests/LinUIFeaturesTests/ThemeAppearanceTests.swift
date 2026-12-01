import AppKit
import Foundation
@testable import LinUICore
@testable import LinUIFeatures
import SwiftUI
import Testing

/// The theme colors in a real Light and Dark appearance (PAS-3063): each
/// SwiftUI color resolves to its `ThemePalette` value for the appearance, so
/// the menu bar popover is never dark text on a dark field or light text on a
/// light one. `ThemePaletteTests` (LinUICoreTests) checks the palette's
/// contrast; these check that the app actually draws it.
@MainActor
struct ThemeAppearanceTests {
    @Test(arguments: ThemeAppearance.allCases)
    func themeColorsResolveToThePaletteForTheAppearance(appearance: ThemeAppearance) throws {
        let palette = ThemePalette.palette(for: appearance)
        let solids: [(Color, SyntaxColor)] = [
            (LinUITheme.list, palette.list),
            (LinUITheme.window, palette.window),
            (LinUITheme.banner, palette.banner),
            (LinUITheme.accent, palette.accent),
            (LinUITheme.unread, palette.unread),
            (LinUITheme.secondaryText, palette.secondaryText),
            (LinUITheme.warning, palette.warning),
        ]
        for (color, expected) in solids {
            for resolved in try [Resolve.environment(color, appearance), Resolve.appKit(color, appearance)] {
                #expect(resolved.opacity > 0.99)
                #expect(
                    Resolve.matches(resolved.rgb, expected),
                    "\(appearance): \(resolved.rgb) != \(expected)"
                )
            }
        }
        let layers: [(Color, ThemeColor)] = [
            (LinUITheme.hover, palette.hover),
            (LinUITheme.tagFill, palette.tagFill),
            (LinUITheme.hairline, palette.hairline),
        ]
        for (color, expected) in layers {
            let resolved = try Resolve.environment(color, appearance)
            #expect(Resolve.matches(resolved.rgb, expected.rgb), "\(appearance): \(resolved.rgb)")
            #expect(abs(resolved.opacity - expected.opacity) < 0.01)
        }
    }

    /// The popover's body text is the system's primary color, so check it as
    /// the system resolves it, on the popover and on a hovered row.
    @Test(arguments: ThemeAppearance.allCases)
    func popoverTextIsReadableOnThePopover(appearance: ThemeAppearance) throws {
        let palette = ThemePalette.palette(for: appearance)
        let background = try Resolve.environment(LinUITheme.list, appearance).rgb
        let hovered = palette.hover.composited(over: background)
        let primary = try Resolve.environment(.primary, appearance)
        for surface in [background, hovered] {
            let texts = try [
                primary.composited(over: surface),
                Resolve.environment(LinUITheme.secondaryText, appearance).rgb,
                Resolve.environment(LinUITheme.accent, appearance).rgb,
                Resolve.environment(LinUITheme.warning, appearance).rgb,
            ]
            for text in texts {
                #expect(text.contrast(with: surface) >= 4.5, "\(appearance): \(text) on \(surface)")
            }
            let unread = try Resolve.environment(LinUITheme.unread, appearance).rgb
            #expect(unread.contrast(with: surface) >= 3)
        }
    }

    /// Draws the popover in a window with the given system appearance (what
    /// the menu bar extra's window gets) and saves a PNG next to the others.
    @Test(arguments: ThemeAppearance.allCases)
    func popoverSnapshot(appearance: ThemeAppearance) throws {
        let palette = ThemePalette.palette(for: appearance)
        let image = try Snapshot.render(
            MenuBarPanelSample(errorMessage: "Linear couldn't be reached. Retrying in 30 s."),
            appearance: appearance,
            name: "menu-bar-popover-\(appearance)"
        )
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 3, y: 3)), palette.list))
    }

    @Test(arguments: ThemeAppearance.allCases)
    func hoveredRowSnapshot(appearance: ThemeAppearance) throws {
        let palette = ThemePalette.palette(for: appearance)
        let item = try #require(SampleWorkspace.items.first { $0.isUnread && $0.projectName != nil })
        let row = MenuBarRow(item: item, projectColor: .gray, onOpen: {}, isHovered: true)
            .frame(width: 380)
            .background(LinUITheme.list)
        let image = try Snapshot.render(
            row,
            appearance: appearance,
            name: "menu-bar-row-hovered-\(appearance)"
        )
        // Inside the hover fill's rounded corner, left of the unread dot.
        let hover = palette.hover.composited(over: palette.list)
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 8, y: 4)), hover))
    }

    @Test(arguments: ThemeAppearance.allCases)
    func bannersSnapshot(appearance: ThemeAppearance) throws {
        let palette = ThemePalette.palette(for: appearance)
        let banners = InboxBanners(
            undo: ArchiveUndo(id: UUID(), items: [], message: "Archived “Crash when opening a project”"),
            failure: InboxActionFailure(id: UUID(), message: "Couldn't mark as read. Linear is unreachable."),
            onUndo: {},
            onDismissFailure: {}
        )
        .frame(width: 560)
        .background(LinUITheme.list)
        let image = try Snapshot.render(banners, appearance: appearance, name: "inbox-banners-\(appearance)")
        // The banners are 520 pt wide and centered, inside 16 pt of padding:
        // this is in a banner's leading padding, so it must be the opaque
        // banner surface, not the list showing through.
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 26, y: 22)), palette.banner))
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 3, y: 3)), palette.list))
    }
}

/// Resolves SwiftUI colors to sRGB.
@MainActor
private enum Resolve {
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
private enum Snapshot {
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
private struct RenderedImage {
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
