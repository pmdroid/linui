import Foundation

/// Settings › General › Appearance: follow the system, or force Light or
/// Dark in every LinUI window, the Settings window and the menu bar popover.
/// Stored in `UserDefaults` under its own key, so it survives relaunch and
/// sign-out.
public enum AppearancePreference: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    /// `UserDefaults` key. The raw values are what is stored, so keep them.
    public static let storageKey = "appearance.preference"
    public static let defaultValue = AppearancePreference.system

    public var id: String {
        rawValue
    }

    /// The picker's label.
    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// The appearance LinUI forces, or nil to follow the system.
    public var forcedAppearance: ThemeAppearance? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// The stored choice. A missing or unknown value is `defaultValue`,
    /// like `@AppStorage` reads it.
    public static func stored(in defaults: UserDefaults) -> AppearancePreference {
        defaults.string(forKey: storageKey).flatMap(AppearancePreference.init(rawValue:)) ?? defaultValue
    }
}
