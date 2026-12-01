import Foundation

/// The signed-in Linear user and the workspace the OAuth grant belongs to.
public struct LinearAccount: Equatable, Sendable, Codable {
    public var userID: String
    /// Full name, for example "Pascal Matthiesen".
    public var name: String
    /// Linear's short handle, for example "pascal".
    public var displayName: String
    public var email: String
    public var avatarURL: URL?
    public var workspaceID: String
    public var workspaceName: String
    /// The workspace slug in `linear.app/<urlKey>`.
    public var workspaceURLKey: String

    public init(
        userID: String,
        name: String,
        displayName: String,
        email: String,
        avatarURL: URL?,
        workspaceID: String,
        workspaceName: String,
        workspaceURLKey: String
    ) {
        self.userID = userID
        self.name = name
        self.displayName = displayName
        self.email = email
        self.avatarURL = avatarURL
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.workspaceURLKey = workspaceURLKey
    }

    /// `https://linear.app/<urlKey>`, or nil when the slug is not a URL path.
    public var workspaceURL: URL? {
        guard !workspaceURLKey.isEmpty,
              workspaceURLKey.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else {
            return nil
        }
        return URL(string: "https://linear.app/\(workspaceURLKey)")
    }

    /// The user as a `Person`, for avatars.
    public var person: Person {
        Person(id: userID, displayName: name.isEmpty ? displayName : name, avatarURL: avatarURL)
    }

    /// The fictional account shown while browsing the sample workspace.
    public static let sample = LinearAccount(
        userID: SampleWorkspace.viewer.id,
        name: SampleWorkspace.viewerName,
        displayName: SampleWorkspace.viewer.id,
        email: "pascal@northwind.example",
        avatarURL: nil,
        workspaceID: "northwind",
        workspaceName: SampleWorkspace.name,
        workspaceURLKey: "northwind"
    )
}

/// Loads the signed-in account. `LinearAPI` asks Linear's `viewer` query.
public protocol AccountFetching: Sendable {
    func fetchAccount() async throws -> LinearAccount
}
