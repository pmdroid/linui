import Foundation

/// An sRGB color with components in 0...1.
public struct RGBColor: Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `0xRRGGBB`
    public init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// WCAG 2 relative luminance.
    public var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.040_45 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2 contrast ratio between two colors, from 1 to 21.
    public func contrast(with other: RGBColor) -> Double {
        let lighter = max(luminance, other.luminance)
        let darker = min(luminance, other.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

public enum HighlightAppearance: String, Equatable, Sendable, CaseIterable {
    case light
    case dark
}

/// Token colors plus the diff row backgrounds they are drawn on. Every token
/// color keeps at least WCAG AA contrast (4.5:1) on all three backgrounds;
/// `HighlightPaletteTests` enforces it.
public struct HighlightPalette: Equatable, Sendable {
    public var background: RGBColor
    public var additionBackground: RGBColor
    public var deletionBackground: RGBColor
    public var hunkHeader: RGBColor
    public var hunkHeaderBackground: RGBColor
    private var tokens: [TokenKind: RGBColor]

    public func color(for kind: TokenKind) -> RGBColor {
        tokens[kind] ?? tokens[.plain] ?? RGBColor(hex: 0x808080)
    }

    /// The row background for a diff line.
    public func background(for kind: DiffLineKind) -> RGBColor {
        switch kind {
        case .addition: additionBackground
        case .deletion: deletionBackground
        case .hunkHeader: hunkHeaderBackground
        case .context, .note: background
        }
    }

    /// Token kinds that have their own color instead of the plain fallback.
    public var coloredKinds: Set<TokenKind> {
        Set(tokens.keys)
    }

    public static func palette(for appearance: HighlightAppearance) -> HighlightPalette {
        switch appearance {
        case .light: light
        case .dark: dark
        }
    }

    /// Matches the app's dark window (`LinUITheme.detail`, #1A1B1F).
    public static let dark = HighlightPalette(
        background: RGBColor(hex: 0x1A1B1F),
        additionBackground: RGBColor(hex: 0x1C2E24),
        deletionBackground: RGBColor(hex: 0x33201F),
        hunkHeader: RGBColor(hex: 0x9DA7B3),
        hunkHeaderBackground: RGBColor(hex: 0x1D2333),
        tokens: [
            .plain: RGBColor(hex: 0xE6EDF3),
            .keyword: RGBColor(hex: 0xFF7B72),
            .type: RGBColor(hex: 0xFFA657),
            .literal: RGBColor(hex: 0x79C0FF),
            .string: RGBColor(hex: 0xA5D6FF),
            .number: RGBColor(hex: 0x79C0FF),
            .comment: RGBColor(hex: 0x9198A1),
            .function: RGBColor(hex: 0xD2A8FF),
            .attribute: RGBColor(hex: 0x7EE787),
            .property: RGBColor(hex: 0x79C0FF),
            .heading: RGBColor(hex: 0x79C0FF),
            .emphasis: RGBColor(hex: 0xFFA657),
            .link: RGBColor(hex: 0xA5D6FF),
            .code: RGBColor(hex: 0xA5D6FF),
        ]
    )

    public static let light = HighlightPalette(
        background: RGBColor(hex: 0xFFFFFF),
        additionBackground: RGBColor(hex: 0xE6FFEC),
        deletionBackground: RGBColor(hex: 0xFFEBE9),
        hunkHeader: RGBColor(hex: 0x59636E),
        hunkHeaderBackground: RGBColor(hex: 0xDDF4FF),
        tokens: [
            .plain: RGBColor(hex: 0x1F2328),
            .keyword: RGBColor(hex: 0xCF222E),
            .type: RGBColor(hex: 0x953800),
            .literal: RGBColor(hex: 0x0550AE),
            .string: RGBColor(hex: 0x0A3069),
            .number: RGBColor(hex: 0x0550AE),
            .comment: RGBColor(hex: 0x59636E),
            .function: RGBColor(hex: 0x6639BA),
            .attribute: RGBColor(hex: 0x116329),
            .property: RGBColor(hex: 0x0550AE),
            .heading: RGBColor(hex: 0x0550AE),
            .emphasis: RGBColor(hex: 0x953800),
            .link: RGBColor(hex: 0x0A3069),
            .code: RGBColor(hex: 0x0A3069),
        ]
    )
}
