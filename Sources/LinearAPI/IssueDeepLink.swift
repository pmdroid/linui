import Foundation

public struct IssueDeepLink: Equatable, Sendable {
    public let issueID: String
    public let workspaceID: String?

    public init(issueID: String, workspaceID: String? = nil) {
        self.issueID = issueID
        self.workspaceID = workspaceID
    }

    public var url: URL? {
        guard Self.isIssueID(issueID) else { return nil }
        var components = URLComponents()
        components.scheme = AppIdentity.bundleID
        components.host = "issue"
        components.path = "/" + issueID
        if let workspaceID {
            components.queryItems = [URLQueryItem(name: "workspace", value: workspaceID)]
        }
        return components.url
    }

    public init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == AppIdentity.bundleID,
              components.host?.lowercased() == "issue",
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil, components.percentEncodedPath.hasPrefix("/")
        else { return nil }
        let issueID = String(components.percentEncodedPath.dropFirst())
        guard Self.isIssueID(issueID) else { return nil }
        let workspaceID = components.queryItems?.first(where: { $0.name == "workspace" })?.value
        self.init(issueID: issueID, workspaceID: workspaceID)
    }

    private static func isIssueID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9_-]*\z"#, options: .regularExpression) != nil
    }
}
