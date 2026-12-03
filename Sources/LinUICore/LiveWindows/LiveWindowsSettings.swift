import Foundation

/// Settings › Experimental › Live windows, stored in `UserDefaults`. They are
/// preferences of this Mac, not account data, so they survive sign-out.
///
/// The switch is off by default. While it is off LinUI doesn't touch
/// ScreenCaptureKit and never asks for Screen Recording.
public struct LiveWindowsSettings {
    public static let enabledKey = "experimental.liveWindows.enabled"
    public static let enabledDefault = false
    public static let appsKey = "experimental.liveWindows.apps"
    public static let panelExpandedKey = "experimental.liveWindows.panelExpanded"
    public static let windowPicksKey = "experimental.liveWindows.windowPicks"
    public static let appChoicesKey = "experimental.liveWindows.appChoices"
    /// Set once LinUI has asked macOS for Screen Recording, which shows its
    /// prompt only the first time.
    public static let permissionRequestedKey = "experimental.liveWindows.permissionRequested"
    /// Open links in embedded Chrome. Only matters while the switch is on.
    public static let opensLinksInChromeKey = "experimental.liveWindows.openLinksInChrome"
    public static let opensLinksInChromeDefault = true
    /// Panel width, tile split, zoom, hidden, collapsed and popped-out apps.
    public static let layoutKey = "experimental.liveWindows.layout"
    /// Set once LinUI has asked macOS for Accessibility, on a first
    /// interaction with a picture.
    public static let accessibilityRequestedKey = "experimental.liveWindows.accessibilityRequested"
    public static let inputDeliveryKey = "experimental.liveWindows.inputDelivery"

    /// Frames per second a stream delivers at most while nobody interacts.
    /// 15 before the Metal frame path (PAS-3223), when every frame cost a
    /// CPU copy; ScreenCaptureKit sends nothing while the window is still.
    public static let framesPerSecond = 30
    /// Frames per second while you click or type in a picture.
    public static let interactiveFramesPerSecond = 60

    private let defaults: UserDefaults

    /// See `LiveCaptureProfile.current(in:)`.
    public var captureProfile: LiveCaptureProfile {
        LiveCaptureProfile.current(in: defaults)
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether the switch is on. False when it was never set.
    public static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? enabledDefault
    }

    public var isEnabled: Bool {
        get { Self.isEnabled(in: defaults) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    /// The watched apps, in panel order. `WatchedApp.defaults` until changed.
    public var apps: [WatchedApp] {
        get { decode([WatchedApp].self, forKey: Self.appsKey) ?? WatchedApp.defaults }
        nonmutating set { encode(newValue, forKey: Self.appsKey) }
    }

    /// The panel starts open; collapsing it is remembered.
    public var isPanelExpanded: Bool {
        get { defaults.object(forKey: Self.panelExpandedKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.panelExpandedKey) }
    }

    /// Links clicked in LinUI open in Chrome and show in the panel. On until
    /// turned off; with the Live windows switch off it does nothing.
    public var opensLinksInChrome: Bool {
        get { defaults.object(forKey: Self.opensLinksInChromeKey) as? Bool ?? Self.opensLinksInChromeDefault }
        nonmutating set { defaults.set(newValue, forKey: Self.opensLinksInChromeKey) }
    }

    public var permissionRequested: Bool {
        get { defaults.bool(forKey: Self.permissionRequestedKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.permissionRequestedKey) }
    }

    public var accessibilityRequested: Bool {
        get { defaults.bool(forKey: Self.accessibilityRequestedKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.accessibilityRequestedKey) }
    }

    /// Background posting until changed.
    public var inputDelivery: LiveInputDelivery {
        get {
            defaults.string(forKey: Self.inputDeliveryKey)
                .flatMap(LiveInputDelivery.init(rawValue:)) ?? .background
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.inputDeliveryKey) }
    }

    public var layout: LiveWindowsLayout {
        get { decode(LiveWindowsLayout.self, forKey: Self.layoutKey) ?? LiveWindowsLayout() }
        nonmutating set { encode(newValue, forKey: Self.layoutKey) }
    }

    /// The last window picked per watched app id.
    public var windowPicks: [String: LiveWindowPick] {
        get { decode([String: LiveWindowPick].self, forKey: Self.windowPicksKey) ?? [:] }
        nonmutating set { encode(newValue, forKey: Self.windowPicksKey) }
    }

    /// The app picked per watched app id when several running apps matched.
    public var appChoices: [String: LiveAppChoice] {
        get { decode([String: LiveAppChoice].self, forKey: Self.appChoicesKey) ?? [:] }
        nonmutating set { encode(newValue, forKey: Self.appChoicesKey) }
    }

    private func decode<Value: Decodable>(_: Value.Type, forKey key: String) -> Value? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private func encode(_ value: some Encodable, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else {
            return
        }
        defaults.set(data, forKey: key)
    }
}
