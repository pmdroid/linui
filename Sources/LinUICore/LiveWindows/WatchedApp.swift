import Foundation

/// An app whose window Settings › Experimental › Live windows shows in the
/// main window's panel. It is found among the running apps by bundle id, by
/// name, or both (`LiveAppMatcher`).
public struct WatchedApp: Identifiable, Hashable, Sendable, Codable {
    /// Stable across launches: window picks and app choices are saved under it.
    public var id: String
    /// What the panel calls it, and the name matched when there is no bundle
    /// id or no running app has that bundle id.
    public var name: String
    /// Matched first, ignoring case. Nil matches by `name` only.
    public var bundleID: String?

    public init(id: String = UUID().uuidString, name: String, bundleID: String? = nil) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundle = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bundleID = bundle?.isEmpty == false ? bundle : nil
    }

    /// Google Chrome, by its bundle id.
    public static let chrome = WatchedApp(id: "chrome", name: "Google Chrome", bundleID: "com.google.Chrome")
    /// Grok Bot, by name. Its bundle id is whatever the running app reports;
    /// LinUI doesn't guess one.
    public static let grokBot = WatchedApp(id: "grok-bot", name: "Grok Bot")

    /// The list a new install starts with, and what Restore Defaults brings back.
    public static let defaults: [WatchedApp] = [chrome, grokBot]

    /// Neither a name nor a bundle id: nothing could ever match it.
    public var isEmpty: Bool {
        name.isEmpty && bundleID == nil
    }

    /// The panel's title for it: the name, or the bundle id when it has none.
    public var title: String {
        name.isEmpty ? bundleID ?? "" : name
    }
}

/// A running app, as the capture backend reports it.
public struct LiveRunningApp: Identifiable, Hashable, Sendable {
    public var pid: Int32
    public var bundleID: String?
    public var name: String
    /// A regular app with a Dock icon, not an agent or background helper.
    public var isRegular: Bool

    public var id: Int32 {
        pid
    }

    public init(pid: Int32, bundleID: String?, name: String, isRegular: Bool) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.isRegular = isRegular
    }
}

/// The app the user picked when several running apps matched one watched app.
public struct LiveAppChoice: Hashable, Sendable, Codable {
    /// Process id: tells apart two copies of one app, until it quits.
    public var pid: Int32?
    public var bundleID: String?

    public init(pid: Int32?, bundleID: String?) {
        self.pid = pid
        self.bundleID = bundleID
    }

    public init(_ app: LiveRunningApp) {
        self.init(pid: app.pid, bundleID: app.bundleID)
    }
}

/// Which running app a watched app refers to.
public enum LiveAppMatch: Equatable, Sendable {
    case notRunning
    case running(LiveRunningApp)
    /// Several apps match and none was picked: the user picks one.
    case ambiguous([LiveRunningApp])
}

/// Finds a watched app among the running apps. Free of ScreenCaptureKit, so
/// it is tested without a display or Screen Recording permission.
public enum LiveAppMatcher {
    /// Apps with the watched bundle id (ignoring case). When it has none, or
    /// no running app has it, apps whose name matches `WatchedApp.name`
    /// ignoring case, spaces and punctuation ("Grok Bot" matches "GrokBot").
    public static func candidates(for app: WatchedApp, in running: [LiveRunningApp]) -> [LiveRunningApp] {
        if let bundleID = app.bundleID {
            let byBundle = running.filter { candidate in
                candidate.bundleID?.caseInsensitiveCompare(bundleID) == .orderedSame
            }
            if !byBundle.isEmpty {
                return byBundle
            }
        }
        let wanted = normalizedName(app.name)
        guard !wanted.isEmpty else {
            return []
        }
        return running.filter { normalizedName($0.name) == wanted }
    }

    /// Prefers regular (non-background) apps, then the user's earlier
    /// choice. Still more than one: `.ambiguous`, sorted by name and pid.
    public static func match(
        _ app: WatchedApp,
        in running: [LiveRunningApp],
        chosen: LiveAppChoice? = nil
    ) -> LiveAppMatch {
        var found = candidates(for: app, in: running)
        let regular = found.filter(\.isRegular)
        if !regular.isEmpty {
            found = regular
        }
        if found.isEmpty {
            return .notRunning
        }
        if found.count == 1 {
            return .running(found[0])
        }
        if let chosen {
            if let pid = chosen.pid, let hit = found.first(where: { $0.pid == pid }) {
                return .running(hit)
            }
            if let bundleID = chosen.bundleID {
                let same = found.filter { $0.bundleID == bundleID }
                if same.count == 1 {
                    return .running(same[0])
                }
            }
        }
        return .ambiguous(found.sorted { lhs, rhs in
            lhs.name == rhs.name ? lhs.pid < rhs.pid : lhs.name < rhs.name
        })
    }

    /// Lowercased letters and digits only.
    public static func normalizedName(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
