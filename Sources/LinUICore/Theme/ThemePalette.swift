import Foundation

/// Light or Dark, for the app theme. The same two cases as the diff
/// highlighting, so a view resolves both from one color scheme.
public typealias ThemeAppearance = HighlightAppearance

/// A theme color: an sRGB color drawn at `opacity` over what is below it.
/// Hairlines, cards and hover fills are translucent, so they need a
/// per-appearance base color too (black on Light, white on Dark).
public struct ThemeColor: Equatable, Hashable, Sendable {
    public var rgb: SyntaxColor
    public var opacity: Double

    public init(_ rgb: SyntaxColor, opacity: Double = 1) {
        self.rgb = rgb
        self.opacity = opacity
    }

    /// `0xRRGGBB`
    public init(hex: UInt32, opacity: Double = 1) {
        self.init(SyntaxColor(hex: hex), opacity: opacity)
    }

    public static func white(_ opacity: Double) -> ThemeColor {
        ThemeColor(hex: 0xFFFFFF, opacity: opacity)
    }

    public static func black(_ opacity: Double) -> ThemeColor {
        ThemeColor(hex: 0x000000, opacity: opacity)
    }

    /// The opaque color seen when this is drawn over `background`.
    public func composited(over background: SyntaxColor) -> SyntaxColor {
        func blend(_ top: Double, _ bottom: Double) -> Double {
            top * opacity + bottom * (1 - opacity)
        }
        return SyntaxColor(
            red: blend(rgb.red, background.red),
            green: blend(rgb.green, background.green),
            blue: blend(rgb.blue, background.blue)
        )
    }
}

/// The app's colors for one appearance. `LinUITheme` (LinUIFeatures) turns
/// `light` and `dark` into adaptive SwiftUI colors, so every window and the
/// menu bar popover follow the system appearance.
///
/// Text colors (`accent`, `link`, `secondaryText`, `warning`, and the system label the
/// views draw body text in) keep WCAG AA contrast (4.5:1) on every surface,
/// and indicator colors (`unread`, the notification tints) keep 3:1;
/// `ThemePaletteTests` enforces both.
public struct ThemePalette: Equatable, Sendable {
    // Opaque surfaces.
    public var window: SyntaxColor
    public var sidebar: SyntaxColor
    public var list: SyntaxColor
    public var detail: SyntaxColor
    public var selection: SyntaxColor
    /// Floating banners (undo, errors). Opaque, because they sit on top of
    /// list rows.
    public var banner: SyntaxColor

    // Translucent layers, drawn over a surface.
    public var hairline: ThemeColor
    public var card: ThemeColor
    /// A hovered row.
    public var hover: ThemeColor
    /// Count badges and tag capsules.
    public var tagFill: ThemeColor
    /// A selected choice in a small picker.
    public var selectedFill: ThemeColor
    public var codeBackground: ThemeColor
    public var quoteBar: ThemeColor
    public var mentionBackground: ThemeColor
    /// The empty side of a split diff row.
    public var diffFiller: ThemeColor

    /// Foregrounds.
    /// Issue identifiers, checked boxes and other accent text.
    public var accent: SyntaxColor
    /// Solid accent fills with white text on them.
    public var accentFill: SyntaxColor
    public var unread: SyntaxColor
    public var link: SyntaxColor
    public var mention: SyntaxColor
    /// Captions and other secondary text. The system's secondary label is
    /// below 4.5:1 on Light, so the popover and banners use this instead.
    public var secondaryText: SyntaxColor
    /// Error and warning text, such as a failed sync.
    public var warning: SyntaxColor
    private var tints: [NotificationTint: SyntaxColor]

    public func tint(_ tint: NotificationTint) -> SyntaxColor {
        tints[tint] ?? secondaryText
    }

    /// The opaque surfaces text is drawn on.
    public var surfaces: [SyntaxColor] {
        [window, sidebar, list, detail, banner]
    }

    public static func palette(for appearance: ThemeAppearance) -> ThemePalette {
        switch appearance {
        case .light: light
        case .dark: dark
        }
    }

    /// LinUI's original dark navy design. `detail` matches
    /// `HighlightPalette.dark.background` (#1A1B1F).
    public static let dark = ThemePalette(
        window: SyntaxColor(hex: 0x16171A),
        sidebar: SyntaxColor(hex: 0x111215),
        list: SyntaxColor(hex: 0x18191D),
        detail: SyntaxColor(hex: 0x1A1B1F),
        selection: SyntaxColor(hex: 0x2A3058),
        banner: SyntaxColor(hex: 0x25272D),
        hairline: .white(0.08),
        card: .white(0.05),
        hover: .white(0.06),
        tagFill: .white(0.08),
        selectedFill: .white(0.10),
        codeBackground: .white(0.08),
        quoteBar: .white(0.18),
        mentionBackground: ThemeColor(hex: 0x5E6AD2, opacity: 0.24),
        diffFiller: .white(0.02),
        accent: SyntaxColor(hex: 0x8A93F0),
        accentFill: SyntaxColor(hex: 0x5E6AD2),
        unread: SyntaxColor(hex: 0x5A8AFA),
        link: SyntaxColor(hex: 0x8C9EFF),
        mention: SyntaxColor(hex: 0x9EABFF),
        secondaryText: SyntaxColor(hex: 0x9B9EA7),
        warning: SyntaxColor(hex: 0xF2994A),
        tints: [
            .blue: SyntaxColor(hex: 0x6B8FFA),
            .gray: SyntaxColor(hex: 0x9EA3B3),
            .yellow: SyntaxColor(hex: 0xF2C94C),
            .purple: SyntaxColor(hex: 0xA885F2),
            .green: SyntaxColor(hex: 0x4DB882),
            .red: SyntaxColor(hex: 0xEB6666),
            .orange: SyntaxColor(hex: 0xF2994A),
        ]
    )

    /// Light surfaces with darker accents. `detail` matches
    /// `HighlightPalette.light.background` (#FFFFFF).
    public static let light = ThemePalette(
        window: SyntaxColor(hex: 0xF6F6F8),
        sidebar: SyntaxColor(hex: 0xEFEFF2),
        list: SyntaxColor(hex: 0xFFFFFF),
        detail: SyntaxColor(hex: 0xFFFFFF),
        selection: SyntaxColor(hex: 0xE2E5FA),
        banner: SyntaxColor(hex: 0xFFFFFF),
        hairline: .black(0.10),
        card: .black(0.035),
        hover: .black(0.05),
        tagFill: .black(0.06),
        selectedFill: .black(0.08),
        codeBackground: .black(0.05),
        quoteBar: .black(0.18),
        mentionBackground: ThemeColor(hex: 0x4B54C8, opacity: 0.14),
        diffFiller: .black(0.02),
        accent: SyntaxColor(hex: 0x4B54C8),
        accentFill: SyntaxColor(hex: 0x4B54C8),
        unread: SyntaxColor(hex: 0x2F6AE6),
        link: SyntaxColor(hex: 0x3846D1),
        mention: SyntaxColor(hex: 0x3F47B8),
        secondaryText: SyntaxColor(hex: 0x60636C),
        warning: SyntaxColor(hex: 0x9C4A08),
        tints: [
            .blue: SyntaxColor(hex: 0x2F63D9),
            .gray: SyntaxColor(hex: 0x6B6F7A),
            .yellow: SyntaxColor(hex: 0x9A6B00),
            .purple: SyntaxColor(hex: 0x7A4FD6),
            .green: SyntaxColor(hex: 0x1E8A55),
            .red: SyntaxColor(hex: 0xCF3B3B),
            .orange: SyntaxColor(hex: 0xB85A0B),
        ]
    )
}
