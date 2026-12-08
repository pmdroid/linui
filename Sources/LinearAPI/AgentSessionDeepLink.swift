import Foundation

public struct AgentSessionDeepLink: Equatable, Sendable {
    public let sessionID: String
    public let workspaceID: String

    public init(sessionID: String, workspaceID: String) {
        self.sessionID = sessionID
        self.workspaceID = workspaceID
    }

    public var url: URL? {
        guard Self.isSessionID(sessionID), !workspaceID.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = AppIdentity.agentsBundleID
        components.host = "session"
        components.path = "/" + sessionID
        components.queryItems = [URLQueryItem(name: "workspace", value: workspaceID)]
        return components.url
    }

    public init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == AppIdentity.agentsBundleID,
              components.host?.lowercased() == "session",
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil, components.percentEncodedPath.hasPrefix("/"),
              let workspaceID = components.queryItems?.first(where: { $0.name == "workspace" })?.value,
              !workspaceID.isEmpty
        else { return nil }
        let sessionID = String(components.percentEncodedPath.dropFirst())
        guard Self.isSessionID(sessionID) else { return nil }
        self.init(sessionID: sessionID, workspaceID: workspaceID)
    }

    private static func isSessionID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9_-]*\z"#, options: .regularExpression) != nil
    }
}
