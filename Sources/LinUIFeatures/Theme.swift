import LinUICore
import SwiftUI

/// The app's colors. Each one has a Light and a Dark value from
/// `ThemePalette` and follows the appearance it is drawn in: the system
/// appearance, or a view's `colorScheme`. `ThemePaletteTests` checks their
/// contrast.
enum LinUITheme {
    static let window = solid(\.window)
    static let sidebar = solid(\.sidebar)
    static let list = solid(\.list)
    static let detail = solid(\.detail)
    static let selection = solid(\.selection)
    /// Undo and error banners: opaque, because they float over list rows.
    static let banner = solid(\.banner)
    /// Issue identifiers and other accent text.
    static let accent = solid(\.accent)
    /// Solid accent fills with white text on them.
    static let accentFill = solid(\.accentFill)
    static let unread = solid(\.unread)
    static let link = solid(\.link)
    static let mention = solid(\.mention)
    /// Captions in the menu bar popover and banners. Darker than the
    /// system's secondary label on Light, which is below 4.5:1 on white.
    static let secondaryText = solid(\.secondaryText)
    /// Error and warning text and icons.
    static let warning = solid(\.warning)
    static let hairline = layer(\.hairline)
    static let card = layer(\.card)
    static let hover = layer(\.hover)
    static let tagFill = layer(\.tagFill)
    static let selectedFill = layer(\.selectedFill)
    static let mentionBackground = layer(\.mentionBackground)
    static let codeBackground = layer(\.codeBackground)
    static let quoteBar = layer(\.quoteBar)
    static let diffFiller = layer(\.diffFiller)

    static func tint(_ tint: NotificationTint) -> Color {
        Color(
            light: ThemeColor(ThemePalette.light.tint(tint)),
            dark: ThemeColor(ThemePalette.dark.tint(tint))
        )
    }

    private static func solid(_ key: KeyPath<ThemePalette, SyntaxColor>) -> Color {
        Color(
            light: ThemeColor(ThemePalette.light[keyPath: key]),
            dark: ThemeColor(ThemePalette.dark[keyPath: key])
        )
    }

    private static func layer(_ key: KeyPath<ThemePalette, ThemeColor>) -> Color {
        Color(light: ThemePalette.light[keyPath: key], dark: ThemePalette.dark[keyPath: key])
    }
}

extension Color {
    /// A color that resolves to `light` or `dark` for the appearance it is
    /// drawn in, including a forced `colorScheme` and high-contrast modes.
    /// SwiftUI has no public dynamic color, so this wraps the platform's
    /// (`NSColor`/`UIColor` come in through `import SwiftUI`; this file is the
    /// only one in LinUIFeatures that names them).
    init(light: ThemeColor, dark: ThemeColor) {
        #if os(macOS)
            let dynamic = NSColor(name: nil) { appearance in
                let match = appearance.bestMatch(from: [.aqua, .darkAqua])
                return NSColor(theme: match == .darkAqua ? dark : light)
            }
            self.init(nsColor: dynamic)
        #else
            let dynamic = UIColor { traits in
                UIColor(theme: traits.userInterfaceStyle == .dark ? dark : light)
            }
            self.init(uiColor: dynamic)
        #endif
    }

    init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            value.removeFirst()
        }
        guard value.count == 6, let number = UInt32(value, radix: 16) else {
            return nil
        }
        let red = Double((number >> 16) & 0xFF) / 255
        let green = Double((number >> 8) & 0xFF) / 255
        let blue = Double(number & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }
}

#if os(macOS)
    extension NSColor {
        convenience init(theme color: ThemeColor) {
            self.init(
                srgbRed: CGFloat(color.rgb.red),
                green: CGFloat(color.rgb.green),
                blue: CGFloat(color.rgb.blue),
                alpha: CGFloat(color.opacity)
            )
        }
    }
#else
    extension UIColor {
        convenience init(theme color: ThemeColor) {
            self.init(
                red: CGFloat(color.rgb.red),
                green: CGFloat(color.rgb.green),
                blue: CGFloat(color.rgb.blue),
                alpha: CGFloat(color.opacity)
            )
        }
    }
#endif
