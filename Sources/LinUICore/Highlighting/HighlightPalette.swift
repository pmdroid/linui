import Foundation

/// An sRGB color with components in 0...1.
public struct SyntaxColor: Equatable, Hashable, Sendable {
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
    public func contrast(with other: SyntaxColor) -> Double {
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
    public var background: SyntaxColor
    public var additionBackground: SyntaxColor
    public var deletionBackground: SyntaxColor
    public var hunkHeader: SyntaxColor
    public var hunkHeaderBackground: SyntaxColor
    private var tokens: [TokenKind: SyntaxColor]

    public func color(for kind: TokenKind) -> SyntaxColor {
        tokens[kind] ?? tokens[.plain] ?? SyntaxColor(hex: 0x808080)
    }

    /// The row background for a diff line.
    public func background(for kind: DiffLineKind) -> SyntaxColor {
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
        background: SyntaxColor(hex: 0x1A1B1F),
        additionBackground: SyntaxColor(hex: 0x1C2E24),
        deletionBackground: SyntaxColor(hex: 0x33201F),
        hunkHeader: SyntaxColor(hex: 0x9DA7B3),
        hunkHeaderBackground: SyntaxColor(hex: 0x1D2333),
        tokens: [
            .plain: SyntaxColor(hex: 0xE6EDF3),
            .keyword: SyntaxColor(hex: 0xFF7B72),
            .type: SyntaxColor(hex: 0xFFA657),
            .literal: SyntaxColor(hex: 0x79C0FF),
            .string: SyntaxColor(hex: 0xA5D6FF),
            .number: SyntaxColor(hex: 0x79C0FF),
            .comment: SyntaxColor(hex: 0x9198A1),
            .function: SyntaxColor(hex: 0xD2A8FF),
            .attribute: SyntaxColor(hex: 0x7EE787),
            .property: SyntaxColor(hex: 0x79C0FF),
            .heading: SyntaxColor(hex: 0x79C0FF),
            .emphasis: SyntaxColor(hex: 0xFFA657),
            .link: SyntaxColor(hex: 0xA5D6FF),
            .code: SyntaxColor(hex: 0xA5D6FF),
        ]
    )

    public static let light = HighlightPalette(
        background: SyntaxColor(hex: 0xFFFFFF),
        additionBackground: SyntaxColor(hex: 0xE6FFEC),
        deletionBackground: SyntaxColor(hex: 0xFFEBE9),
        hunkHeader: SyntaxColor(hex: 0x59636E),
        hunkHeaderBackground: SyntaxColor(hex: 0xDDF4FF),
        tokens: [
            .plain: SyntaxColor(hex: 0x1F2328),
            .keyword: SyntaxColor(hex: 0xCF222E),
            .type: SyntaxColor(hex: 0x953800),
            .literal: SyntaxColor(hex: 0x0550AE),
            .string: SyntaxColor(hex: 0x0A3069),
            .number: SyntaxColor(hex: 0x0550AE),
            .comment: SyntaxColor(hex: 0x59636E),
            .function: SyntaxColor(hex: 0x6639BA),
            .attribute: SyntaxColor(hex: 0x116329),
            .property: SyntaxColor(hex: 0x0550AE),
            .heading: SyntaxColor(hex: 0x0550AE),
            .emphasis: SyntaxColor(hex: 0x953800),
            .link: SyntaxColor(hex: 0x0A3069),
            .code: SyntaxColor(hex: 0x0A3069),
        ]
    )
}
