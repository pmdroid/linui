import Foundation
import LinUICore
import SwiftUI

extension AppearancePreference {
    /// The color scheme to force, or nil to follow the system.
    var colorScheme: ColorScheme? {
        forcedAppearance.map { $0 == .dark ? .dark : .light }
    }
}

#if os(macOS)
    extension AppearancePreference {
        /// What `NSApp.appearance` is set to: Aqua or Dark Aqua, or nil so
        /// every window follows the system, also when it changes while
        /// LinUI is open.
        var appKitAppearanceName: NSAppearance.Name? {
            forcedAppearance.map { $0 == .dark ? .darkAqua : .aqua }
        }
    }

    /// Applies Settings › General › Appearance to the whole app on macOS.
    ///
    /// It sets `NSApp.appearance`, which every window without its own
    /// appearance inherits: the inbox and welcome window, the Settings
    /// window, pull request windows, sheets, and the menu bar popover, whose
    /// window `preferredColorScheme` doesn't reach. SwiftUI's `colorScheme`
    /// follows it, so the syntax highlighting palette does too. Changes made
    /// in Settings apply to open windows right away, with or without an
    /// inbox window open.
    @MainActor
    public final class AppAppearance {
        /// The app's, reading `UserDefaults.standard` like `@AppStorage`.
        public static let shared = AppAppearance(defaults: .standard)

        private let defaults: UserDefaults
        private var observer: (any NSObjectProtocol)?

        init(defaults: UserDefaults) {
            self.defaults = defaults
        }

        /// Applies the stored choice now and again whenever it changes. Call
        /// it once AppKit is up, before the first window draws
        /// (`applicationWillFinishLaunching`). Calling it again does nothing.
        public func start() {
            apply()
            guard observer == nil else {
                return
            }
            observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: defaults,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            }
        }

        func stop() {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            observer = nil
        }

        private func apply() {
            Self.apply(AppearancePreference.stored(in: defaults))
        }

        /// Sets `NSApp.appearance` for `preference`. Every defaults change
        /// calls this, so it only touches AppKit when the appearance changes.
        static func apply(_ preference: AppearancePreference) {
            let app = NSApplication.shared
            let name = preference.appKitAppearanceName
            guard app.appearance?.name != name else {
                return
            }
            app.appearance = name.flatMap { NSAppearance(named: $0) }
        }
    }
#endif

/// Forces the stored Appearance on iOS, where each window's scene takes a
/// preferred color scheme. On macOS `AppAppearance` sets it app-wide instead:
/// `preferredColorScheme` there reaches neither the menu bar popover nor a
/// window going back to the system appearance.
struct PreferredAppearance: ViewModifier {
    @AppStorage(AppearancePreference.storageKey)
    private var preference = AppearancePreference.defaultValue

    func body(content: Content) -> some View {
        #if os(iOS)
            content.preferredColorScheme(preference.colorScheme)
        #else
            content
        #endif
    }
}

public extension View {
    /// The stored Appearance on iOS. Does nothing on macOS (`AppAppearance`).
    func preferredAppearance() -> some View {
        modifier(PreferredAppearance())
    }
}
