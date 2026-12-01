import Foundation

/// The workspace and person the sidebar shows: the header's monogram and
/// title, and the footer avatar.
///
/// The sample workspace shows Northwind and its sample viewer. A signed-in
/// window shows the account Linear returned for `viewer`, the same one
/// Settings › Accounts shows, and a neutral placeholder until it loads.
/// It never shows Northwind.
public struct SidebarIdentity: Equatable, Sendable {
    /// The header title.
    public var workspaceName: String
    /// One letter for the header's square, or empty for the placeholder.
    public var monogram: String
    /// The footer avatar. Nil while the account loads.
    public var viewer: Person?
    /// True while the account is not known yet. The header dims instead of
    /// naming a workspace.
    public var isPlaceholder: Bool

    public init(workspaceName: String, monogram: String, viewer: Person?, isPlaceholder: Bool) {
        self.workspaceName = workspaceName
        self.monogram = monogram
        self.viewer = viewer
        self.isPlaceholder = isPlaceholder
    }

    /// The account's workspace name and the account's person.
    public init(account: LinearAccount) {
        let name = account.workspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            workspaceName: name.isEmpty ? Self.placeholderTitle : name,
            monogram: Self.monogram(for: name),
            viewer: account.person,
            isPlaceholder: name.isEmpty
        )
    }

    /// What the sidebar shows for a session.
    /// - Parameters:
    ///   - isSampleWorkspace: true while browsing the sample workspace.
    ///   - account: the signed-in account, nil while it loads or after a
    ///     failed load.
    public init(isSampleWorkspace: Bool, account: LinearAccount?) {
        if isSampleWorkspace {
            self = .sample
        } else if let account, account != .sample {
            // The sample account can't belong to a real sign-in, so a stale
            // one left from the sample workspace shows the placeholder.
            self.init(account: account)
        } else {
            self = .placeholder
        }
    }

    /// Northwind and the sample viewer.
    public static let sample = SidebarIdentity(account: .sample)

    /// Shown while a signed-in account loads, or when it couldn't be loaded.
    public static let placeholder = SidebarIdentity(
        workspaceName: placeholderTitle,
        monogram: "",
        viewer: nil,
        isPlaceholder: true
    )

    static let placeholderTitle = "Linear"

    /// The first letter, uppercased: "Workspace 1" is "W".
    static func monogram(for name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first else {
            return ""
        }
        return String(first).uppercased()
    }
}
