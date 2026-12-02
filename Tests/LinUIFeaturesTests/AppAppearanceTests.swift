import AppKit
import Foundation
@testable import LinUICore
@testable import LinUIFeatures
import SwiftUI
import Testing

/// Settings › General › Appearance (PAS-3064). The choice sets
/// `NSApp.appearance`, and these draw LinUI's windows the way the app does:
/// in windows without an appearance of their own, so they get it from
/// `NSApp`. Each Light and Dark render is saved as a PNG with the other
/// snapshots (`LINUI_SNAPSHOT_DIR`). System sets no appearance, so the
/// host's own appearance decides what it draws; it has no fixed snapshot.
@MainActor
struct AppAppearanceTests {
    @Test
    func preferenceMapsToAppKitAndSwiftUI() {
        #expect(AppearancePreference.system.appKitAppearanceName == nil)
        #expect(AppearancePreference.light.appKitAppearanceName == .aqua)
        #expect(AppearancePreference.dark.appKitAppearanceName == .darkAqua)
        #expect(AppearancePreference.system.colorScheme == nil)
        #expect(AppearancePreference.light.colorScheme == .light)
        #expect(AppearancePreference.dark.colorScheme == .dark)
    }

    /// System clears `NSApp.appearance`, so windows follow macOS again,
    /// including when it switches while LinUI is open.
    @Test
    func systemClearsTheAppAppearance() {
        withAppAppearance(.dark) {
            #expect(NSApplication.shared.appearance?.name == .darkAqua)
            AppAppearance.apply(.system)
            #expect(NSApplication.shared.appearance == nil)
        }
    }

    /// Picking a choice in Settings writes it through `@AppStorage`; open
    /// windows change without a relaunch.
    @Test
    func changingTheStoredChoiceUpdatesTheAppRightAway() async throws {
        let name = "AppAppearanceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let previous = NSApplication.shared.appearance
        let appearance = AppAppearance(defaults: defaults)
        defer {
            appearance.stop()
            NSApplication.shared.appearance = previous
        }

        defaults.set(AppearancePreference.dark.rawValue, forKey: AppearancePreference.storageKey)
        appearance.start()
        #expect(NSApplication.shared.appearance?.name == .darkAqua)

        defaults.set(AppearancePreference.light.rawValue, forKey: AppearancePreference.storageKey)
        #expect(await appearanceBecomes(.aqua))
        defaults.set(AppearancePreference.system.rawValue, forKey: AppearancePreference.storageKey)
        #expect(await appearanceBecomes(nil))
    }

    /// Stores the choice as the picker does, so the snapshot shows it
    /// selected, then puts back what was stored.
    @Test(arguments: [AppearancePreference.light, .dark])
    func settingsGeneralFollowsThePreference(preference: AppearancePreference) throws {
        let defaults = UserDefaults.standard
        let key = AppearancePreference.storageKey
        let stored = defaults.object(forKey: key)
        defer { defaults.set(stored, forKey: key) }
        defaults.set(preference.rawValue, forKey: key)
        let image = try withAppAppearance(AppearancePreference.stored(in: defaults)) {
            try Snapshot.render(
                GeneralSettingsView().frame(width: 480, height: 520),
                appearance: nil,
                name: "appearance-\(preference)-settings-general"
            )
        }
        expectDrawn(image, preference)
    }

    @Test(arguments: [AppearancePreference.light, .dark])
    func homeWindowFollowsThePreference(preference: AppearancePreference) throws {
        let image = try withAppAppearance(preference) {
            try Snapshot.render(
                MainWindow(sync: .sample(), identity: .sample).frame(width: 1100, height: 700),
                appearance: nil,
                name: "appearance-\(preference)-home-window"
            )
        }
        // Offscreen, the sidebar's material and the space past the split
        // view draw white in both appearances, so check the list column:
        // the space below the Home content uses the list background.
        let palette = try ThemePalette.palette(for: #require(preference.forcedAppearance))
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 420, y: 660)), palette.list))
        expectDrawn(image, preference, in: CGRect(x: 250, y: 0, width: 350, height: 700))
    }

    @Test(arguments: [AppearancePreference.light, .dark])
    func narrowInboxHeaderFitsLongProjectTitles(preference: AppearancePreference) throws {
        let shortTitle = "Inbox"
        let projectTitle = "Simplify and secure the Arcade Helm chart"
        var inbox = InboxListView(
            bucket: InboxBucket(id: .project("test"), name: shortTitle, items: []),
            items: [],
            selection: .constant([]),
            openID: nil,
            filter: .constant(.all),
            handlers: InboxActionHandlers(
                toggleRead: { _ in },
                snooze: { _, _ in },
                snoozeCustom: { _ in },
                archive: { _ in },
                archiveAllForIssue: { _ in },
                setRead: { _, _ in },
                archiveSelection: { _ in }
            ),
            markAllCount: 1,
            onMarkAllRead: {},
            grouping: .constant(.none),
            sections: [],
            presentation: InboxSectionPresentation()
        )
        try withAppAppearance(preference) {
            let shortHeader = NSHostingView(rootView: inbox.header.frame(width: 300))
            let shortHeight = shortHeader.fittingSize.height
            for title in [projectTitle, String(repeating: "Supercalifragilisticexpialidocious", count: 5)] {
                inbox.bucket?.name = title
                let longHeader = NSHostingView(rootView: inbox.header.frame(width: 300))
                #expect(abs(longHeader.fittingSize.height - shortHeight) < 1)
            }
            inbox.bucket?.name = projectTitle
            _ = try Snapshot.render(
                inbox.header.frame(width: 300).background(LinUITheme.list),
                appearance: nil,
                name: "appearance-\(preference)-narrow-inbox-header"
            )
        }
    }

    @Test(arguments: [AppearancePreference.light, .dark])
    func welcomeFollowsThePreference(preference: AppearancePreference) throws {
        let image = try withAppAppearance(preference) {
            try Snapshot.render(
                WelcomeView(signIn: { _ in }, browseSampleWorkspace: {}).frame(width: 720, height: 520),
                appearance: nil,
                name: "appearance-\(preference)-welcome"
            )
        }
        let palette = try ThemePalette.palette(for: #require(preference.forcedAppearance))
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 3, y: 3)), palette.window))
    }

    /// The menu bar popover's window is AppKit's, not a scene SwiftUI's
    /// `preferredColorScheme` reaches; it only follows `NSApp.appearance`.
    @Test(arguments: [AppearancePreference.light, .dark])
    func menuBarPopoverFollowsThePreference(preference: AppearancePreference) throws {
        let image = try withAppAppearance(preference) {
            try Snapshot.render(
                MenuBarPanelSample(),
                appearance: nil,
                name: "appearance-\(preference)-menu-bar-popover"
            )
        }
        let palette = try ThemePalette.palette(for: #require(preference.forcedAppearance))
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 3, y: 3)), palette.list))
        expectDrawn(image, preference)
    }

    // MARK: - Helpers

    /// Runs `body` with `preference` applied app-wide, then puts back the
    /// app appearance it found. Synchronous, so no other main-actor test
    /// draws while it is set.
    private func withAppAppearance<T>(
        _ preference: AppearancePreference,
        _ body: () throws -> T
    ) rethrows -> T {
        let previous = NSApplication.shared.appearance
        defer { NSApplication.shared.appearance = previous }
        AppAppearance.apply(preference)
        return try body()
    }

    /// Light windows are mostly near-white, Dark ones near-black.
    private func expectDrawn(
        _ image: RenderedImage,
        _ preference: AppearancePreference,
        in area: CGRect? = nil
    ) {
        let luminance = image.medianLuminance(in: area)
        if preference == .dark {
            #expect(luminance < 0.2, "\(preference): median luminance \(luminance)")
        } else {
            #expect(luminance > 0.6, "\(preference): median luminance \(luminance)")
        }
    }

    /// Waits for the defaults observer, which runs on the main queue. Long
    /// deadline: macOS CI runs these slowly.
    private func appearanceBecomes(_ name: NSAppearance.Name?) async -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if NSApplication.shared.appearance?.name == name {
                return true
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
}
