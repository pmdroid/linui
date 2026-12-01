#if os(macOS)
    import AppKit
    import Foundation
    import LinUICore
    import SwiftUI

    /// Every link clicked in LinUI on the Mac: buttons calling `openURL`,
    /// `Link` views, and Markdown and review-comment links. Each scene
    /// installs it as its `OpenURLAction` (`linkOpener(_:)`).
    ///
    /// `LinkRouter` decides. Links that stay with the system (Live windows
    /// off, ⌘-click, `linui://`, System Settings, Chrome not installed) go
    /// back to SwiftUI's own action, as before. The rest open in Google Chrome
    /// in the background, and the Live windows panel shows that window.
    ///
    /// Chrome gets the link from `NSWorkspace` with `activates = false`, so
    /// LinUI keeps focus. Chrome opens a link from another app as a new tab
    /// in its last active window, or launches with it, so no AppleScript (and
    /// no Automation permission) is needed.
    @MainActor
    final class LinkOpener {
        private let liveWindows: LiveWindowsController

        init(liveWindows: LiveWindowsController) {
            self.liveWindows = liveWindows
        }

        /// Where Google Chrome is installed, if it is.
        private var chromeURL: URL? {
            WatchedApp.chrome.bundleID
                .flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        }

        /// Opens the link in Chrome and the panel when `LinkRouter` says so.
        /// False leaves it to SwiftUI's own action (the default browser, or
        /// the app for the URL's scheme).
        func handle(_ url: URL) -> Bool {
            let chrome = chromeURL
            let state = LinkRoutingState(
                liveWindowsOn: liveWindows.isArmed,
                opensLinksInChrome: liveWindows.opensLinksInChrome,
                chromeInstalled: chrome != nil
            )
            guard LinkRouter
                .destination(for: url, state: state, modifiers: Self.heldModifiers()) == .embeddedChrome,
                let chrome
            else {
                return false
            }
            showMainWindowIfNeeded()
            Task {
                let opened = await liveWindows.showOpenedLink {
                    await Self.open(url, inChromeAt: chrome)
                }
                if !opened {
                    // Chrome couldn't take it: the default browser, as before.
                    _ = NSWorkspace.shared.open(url)
                }
            }
            return true
        }

        /// The keys held during the click that opened the link.
        private static func heldModifiers() -> LinkClickModifiers {
            let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
            var modifiers: LinkClickModifiers = []
            if flags.contains(.command) {
                modifiers.insert(.command)
            }
            if flags.contains(.option) {
                modifiers.insert(.option)
            }
            return modifiers
        }

        /// The panel lives in the main window. A link from the menu bar
        /// popover, Settings or a pull request window, with no main window
        /// showing the panel, opens one.
        private func showMainWindowIfNeeded() {
            guard liveWindows.panelsOnScreen == 0 else {
                return
            }
            MainWindowScene.open(InboxDeepLink.url(itemID: nil))
        }

        /// Hands the link to Chrome without bringing Chrome forward. Launches
        /// Chrome when it isn't running. Nonisolated: `NSWorkspace` calls back
        /// on a background queue.
        private nonisolated static func open(_ url: URL, inChromeAt chrome: URL) async -> Bool {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            return await withCheckedContinuation { continuation in
                NSWorkspace.shared
                    .open(
                        [url],
                        withApplicationAt: chrome,
                        configuration: configuration
                    ) { @Sendable _, error in
                        continuation.resume(returning: error == nil)
                    }
            }
        }
    }

    extension View {
        /// Sends this scene's link clicks through `opener`.
        func linkOpener(_ opener: LinkOpener) -> some View {
            environment(\.openURL, OpenURLAction { url in
                // SwiftUI opens links on the main thread.
                let handled = MainActor.assumeIsolated {
                    opener.handle(url)
                }
                return handled ? .handled : .systemAction
            })
        }
    }
#endif
