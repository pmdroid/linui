import Foundation
import LinUICore
import Testing

/// Settings › General › Appearance (PAS-3064).
struct AppearancePreferenceTests {
    private func makeDefaults() throws -> UserDefaults {
        let name = "AppearancePreferenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test
    func defaultsToSystem() throws {
        let defaults = try makeDefaults()
        #expect(AppearancePreference.stored(in: defaults) == .system)
        #expect(AppearancePreference.defaultValue == .system)
    }

    /// `@AppStorage` writes the raw value, so a stored choice reads back
    /// after a relaunch.
    @Test(arguments: AppearancePreference.allCases)
    func readsBackTheStoredChoice(preference: AppearancePreference) throws {
        let defaults = try makeDefaults()
        defaults.set(preference.rawValue, forKey: AppearancePreference.storageKey)
        #expect(AppearancePreference.stored(in: defaults) == preference)
    }

    @Test
    func unknownStoredValueFallsBackToSystem() throws {
        let defaults = try makeDefaults()
        defaults.set("sepia", forKey: AppearancePreference.storageKey)
        #expect(AppearancePreference.stored(in: defaults) == .system)
    }

    /// The stored strings and the key are what earlier launches wrote.
    @Test
    func storedValuesAreStable() {
        #expect(AppearancePreference.storageKey == "appearance.preference")
        // Outside #expect: on Linux the macro can't take a key-path call.
        let stored = AppearancePreference.allCases.map(\.rawValue)
        let titles = AppearancePreference.allCases.map(\.title)
        #expect(stored == ["system", "light", "dark"])
        #expect(titles == ["System", "Light", "Dark"])
    }

    @Test
    func systemForcesNothingAndTheOthersForceTheirAppearance() {
        #expect(AppearancePreference.system.forcedAppearance == nil)
        #expect(AppearancePreference.light.forcedAppearance == .light)
        #expect(AppearancePreference.dark.forcedAppearance == .dark)
    }
}
