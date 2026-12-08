import Foundation

public enum AppSwitchTarget: String, CaseIterable, Identifiable, Sendable {
    case inbox
    case agents

    public var id: Self {
        self
    }

    public var title: String {
        switch self {
        case .inbox: "Inbox"
        case .agents: "Agents"
        }
    }

    public var appName: String {
        switch self {
        case .inbox: "LinUI"
        case .agents: "LinUI Agents"
        }
    }

    public var bundleID: String {
        switch self {
        case .inbox: "com.pmdroid.linui"
        case .agents: "com.pmdroid.linui.agents"
        }
    }

    private var switchHost: String {
        "switch-window"
    }

    public func switchURL(frame: CGRect?) -> URL? {
        var components = URLComponents()
        components.scheme = bundleID
        components.host = switchHost
        if let frame {
            let values = [frame.origin.x, frame.origin.y, frame.width, frame.height]
            components.queryItems = [URLQueryItem(
                name: "frame",
                value: values.map { String(Double($0)) }
                    .joined(separator: ",")
            )]
        }
        return components.url
    }

    public func isSwitchURL(_ url: URL) -> Bool {
        url.scheme == bundleID && url.host == switchHost
    }

    public func windowFrame(from url: URL) -> CGRect? {
        guard isSwitchURL(url),
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let value = query.first(where: { $0.name == "frame" })?.value
        else { return nil }

        let parts = value.split(separator: ",", omittingEmptySubsequences: false)
        let values = parts.compactMap { Double($0) }
        guard parts.count == 4, values.count == 4, values.allSatisfy(\.isFinite),
              values[2] > 0, values[3] > 0
        else { return nil }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
}
