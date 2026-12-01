import Foundation

/// Where a clicked link opens.
public enum LinkDestination: Equatable, Sendable {
    /// The system default browser, or the app that owns the URL's scheme
    /// (`linui://`, System Settings): what SwiftUI does on its own.
    case system
    /// Google Chrome, in the background, shown in the Live windows panel.
    case embeddedChrome
}

/// The modifier keys held while a link was clicked.
public struct LinkClickModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// ⌘: always the default browser.
    public static let command = LinkClickModifiers(rawValue: 1 << 0)
    /// ⌥: the panel, even with Open links in embedded Chrome off.
    public static let option = LinkClickModifiers(rawValue: 1 << 1)
}

/// What decides where a link opens, besides the link and the keys held.
public struct LinkRoutingState: Equatable, Sendable {
    /// Settings › Experimental › Live windows.
    public var liveWindowsOn: Bool
    /// Settings › Experimental › Open links in embedded Chrome.
    public var opensLinksInChrome: Bool
    /// Google Chrome is installed on this Mac.
    public var chromeInstalled: Bool

    public init(liveWindowsOn: Bool, opensLinksInChrome: Bool, chromeInstalled: Bool) {
        self.liveWindowsOn = liveWindowsOn
        self.opensLinksInChrome = opensLinksInChrome
        self.chromeInstalled = chromeInstalled
    }
}

/// The rules for where a clicked link opens. Free of AppKit, so every rule
/// is tested on Linux; the macOS `LinkOpener` reads the keys and Chrome and
/// acts on the answer.
///
/// `linear.app` links follow the same rules as any web link: LinUI has no
/// in-app page for a Linear URL, so with the panel on they open in Chrome.
public enum LinkRouter {
    /// - Only `http` and `https` links can go to Chrome. `linui://inbox`
    ///   links, System Settings (`x-apple.systempreferences:`), `mailto:` and
    ///   the rest keep their own handler.
    /// - ⌘ always means the default browser.
    /// - With Live windows off, or Chrome missing, nothing changes.
    /// - ⌥ opens in the panel even with the setting off.
    public static func destination(
        for url: URL,
        state: LinkRoutingState,
        modifiers: LinkClickModifiers = []
    ) -> LinkDestination {
        guard isWebLink(url),
              !modifiers.contains(.command),
              state.liveWindowsOn,
              state.chromeInstalled
        else {
            return .system
        }
        if modifiers.contains(.option) || state.opensLinksInChrome {
            return .embeddedChrome
        }
        return .system
    }

    /// An `http` or `https` URL with a host.
    public static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        return url.host?.isEmpty == false
    }
}
