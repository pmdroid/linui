import Foundation

/// Settings › General › Developer, stored in `UserDefaults`. Preferences,
/// not account data, so they survive sign-out.
public enum DebugPreferences {
    /// Keeps the last inbox responses in memory for debug exports and shows
    /// the Missing data badge on rows. Off by default, so ordinary use keeps
    /// no raw inbox JSON.
    public static let developerModeKey = "debug.developerMode"
    public static let developerModeDefault = false
    /// Debug exports replace names and email addresses with short hashes.
    public static let hashPersonalDataKey = "debug.hashPersonalData"
    public static let hashPersonalDataDefault = true
    /// Debug exports name the Linear workspace by id. Never by name.
    public static let includeWorkspaceIDKey = "debug.includeWorkspaceID"
    public static let includeWorkspaceIDDefault = false

    public static func developerMode(in defaults: UserDefaults) -> Bool {
        bool(developerModeKey, in: defaults, default: developerModeDefault)
    }

    public static func hashPersonalData(in defaults: UserDefaults) -> Bool {
        bool(hashPersonalDataKey, in: defaults, default: hashPersonalDataDefault)
    }

    public static func includeWorkspaceID(in defaults: UserDefaults) -> Bool {
        bool(includeWorkspaceIDKey, in: defaults, default: includeWorkspaceIDDefault)
    }

    private static func bool(_ key: String, in defaults: UserDefaults, default fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }
}
