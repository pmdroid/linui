import SwiftUI

/// Small differences between the Mac window and the iPhone/iPad app, kept in
/// one place so the views stay shared.
enum LinUIPlatform {
    // How sign-out messages name the device.
    #if os(macOS)
        static let deviceName = "this Mac"
    #else
        static let deviceName = "this device"
    #endif
}

extension EnvironmentValues {
    /// Opens Settings where the platform has no Settings menu item (iOS).
    /// `RootView` sets it on iOS. On macOS it stays nil and Settings opens with ⌘,.
    @Entry var openLinUISettings: (@MainActor @Sendable () -> Void)?
}

extension View {
    /// The Mac window's minimum size. iPhone and iPad size the app themselves.
    func macWindowMinimumSize() -> some View {
        #if os(macOS)
            frame(minWidth: 960, minHeight: 640)
        #else
            self
        #endif
    }

    /// An inline navigation-bar title on iOS, where a compact split view
    /// becomes a stack with a bar per column. On macOS the window keeps its
    /// own title.
    func compactNavigationTitle(_ title: String) -> some View {
        #if os(iOS)
            navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        #else
            self
        #endif
    }

    /// Lets views below open Settings (iOS: a sheet).
    func onOpenSettings(_ action: @escaping @MainActor @Sendable () -> Void) -> some View {
        environment(\.openLinUISettings, action)
    }
}
