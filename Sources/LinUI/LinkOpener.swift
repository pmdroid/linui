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
    @MainActor
    final class LinkOpener {
        private let liveWindows: LiveWindowsController
        private var latestLink = UUID()

        init(liveWindows: LiveWindowsController) {
            self.liveWindows = liveWindows
        }

        /// Opens the link in Chrome and the panel when `LinkRouter` says so.
        /// False leaves it to SwiftUI's own action (the default browser, or
        /// the app for the URL's scheme).
        func handle(_ url: URL) -> Bool {
            let link = UUID()
            latestLink = link
            let workspace = NSWorkspace.shared
            let chromeID = WatchedApp.chrome.bundleID
            let chrome = chromeID.flatMap { workspace.urlForApplication(withBundleIdentifier: $0) }
            let state = LinkRoutingState(
                liveWindowsOn: liveWindows.isArmed,
                opensLinksInChrome: liveWindows.opensLinksInChrome,
                chromeInstalled: chrome != nil
            )
            guard LinkRouter
                .destination(for: url, state: state, modifiers: Self.heldModifiers()) == .embeddedChrome,
                let chrome, let chromeID
            else {
                return false
            }
            showMainWindowIfNeeded()
            Task {
                let restoreFocus = NSApp.isActive
                let notifications = workspace.notificationCenter
                // Chrome can activate after Launch Services reports success.
                let activation = notifications.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard restoreFocus, self?.latestLink == link else { return }
                        Self.restoreFocus(from: chromeID)
                    }
                }
                defer { notifications.removeObserver(activation) }

                let opened = await liveWindows.showOpenedLink {
                    let opened: Bool = if UserDefaults.standard.bool(forKey: LiveCDPInput.enabledKey) {
                        Self.openInCDPChrome(url, at: chrome)
                    } else {
                        await Self.openInChrome(url, at: chrome, bundleID: chromeID) != nil
                    }
                    if restoreFocus, latestLink == link {
                        Self.restoreFocus(from: chromeID)
                    }
                    return opened
                }
                if !opened {
                    let app = try? await workspace.open(url, configuration: Self.backgroundConfiguration())
                    if restoreFocus, latestLink == link, let bundleID = app?.bundleIdentifier {
                        Self.restoreFocus(from: bundleID)
                    }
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

        private static func restoreFocus(from bundleID: String) {
            guard !NSApp.isActive,
                  NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
            else {
                return
            }
            NSApp.activate()
        }

        private static func backgroundConfiguration() -> NSWorkspace.OpenConfiguration {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            return configuration
        }

        private static func openInCDPChrome(_ url: URL, at chrome: URL) -> Bool {
            guard let executable = Bundle(url: chrome)?.executableURL,
                  let support = FileManager.default.urls(
                      for: .applicationSupportDirectory,
                      in: .userDomainMask
                  ).first
            else { return false }
            let profile = support.appendingPathComponent("LinUI/Live Chrome", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
                let process = Process()
                process.executableURL = executable
                process.arguments = [
                    "--user-data-dir=\(profile.path)",
                    "--remote-debugging-address=127.0.0.1",
                    "--remote-debugging-port=\(LiveCDPInput.chromePort)",
                    "--new-window",
                    url.absoluteString,
                ]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try process.run()
                return true
            } catch {
                return false
            }
        }

        private static func openInChrome(
            _ url: URL,
            at chrome: URL,
            bundleID: String
        ) async -> NSRunningApplication? {
            let configuration = backgroundConfiguration()
            let coldLaunch = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
            configuration.hides = coldLaunch
            let app = try? await NSWorkspace.shared.open(
                [url],
                withApplicationAt: chrome,
                configuration: configuration
            )
            if coldLaunch {
                // The tile follows on-screen windows, so reveal the window after the hidden launch.
                _ = app?.unhide()
            }
            return app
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
