import Foundation

/// The marker drawn before a project's name in the sidebar.
///
/// Linear's `Project.icon` is either an emoji or the name of one of Linear's
/// own icons (`"Rocket"`, for example). LinUI can draw an emoji as text, but
/// it has no copy of Linear's icon set, so a named icon falls back to a swatch
/// in the project's color.
public enum ProjectGlyph: Equatable, Sendable {
    case emoji(String, colorHex: String?)
    case swatch(colorHex: String?)

    public init(icon: String?, color: String?) {
        let colorHex = Self.normalizedHex(color)
        if let icon = icon?.trimmingCharacters(in: .whitespacesAndNewlines), Self.isEmoji(icon) {
            self = .emoji(icon, colorHex: colorHex)
        } else {
            self = .swatch(colorHex: colorHex)
        }
    }

    public var colorHex: String? {
        switch self {
        case let .emoji(_, colorHex), let .swatch(colorHex):
            colorHex
        }
    }

    /// `#RRGGBB` in upper case, or nil when the value is not a 6-digit hex color.
    public static func normalizedHex(_ value: String?) -> String? {
        guard var hex = value?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        if hex.hasPrefix("#") {
            hex.removeFirst()
        }
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else {
            return nil
        }
        return "#" + hex.uppercased()
    }

    /// True for a single emoji, including flags, skin tones, and ZWJ sequences.
    /// Plain digits and `#`, which Unicode also marks as emoji, do not count.
    static func isEmoji(_ value: String) -> Bool {
        guard value.count == 1, let character = value.first else {
            return false
        }
        let scalars = character.unicodeScalars
        if scalars.contains(where: \.properties.isEmojiPresentation) {
            return true
        }
        // Text-default emoji such as ☀ count when followed by VS16 (U+FE0F).
        return scalars.count > 1
            && scalars.contains(where: \.properties.isEmoji)
            && scalars.contains { $0.value == 0xFE0F }
    }
}
