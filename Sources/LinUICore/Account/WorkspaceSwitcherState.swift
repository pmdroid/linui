import Foundation

/// The sidebar header's workspace menu: every signed-in Linear workspace,
/// which one is shown, and the sample workspace as a browse option.
public struct WorkspaceSwitcherState: Equatable, Sendable {
    public struct Option: Identifiable, Equatable, Sendable {
        /// The workspace id.
        public var id: String
        public var name: String
        /// One letter for the menu's square, empty until the account loads.
        public var monogram: String
        /// Who is signed in there, for example "Human 1". Nil until loaded.
        public var userName: String?
        public var isSelected: Bool

        public init(id: String, name: String, monogram: String, userName: String?, isSelected: Bool) {
            self.id = id
            self.name = name
            self.monogram = monogram
            self.userName = userName
            self.isSelected = isSelected
        }
    }

    /// Shown for a workspace whose account hasn't loaded yet.
    public static let unloadedName = "Linear workspace"

    public var workspaces: [Option]
    /// True while browsing the sample workspace.
    public var isSampleSelected: Bool

    /// - Parameters:
    ///   - workspaces: the signed-in workspaces in menu order, with the
    ///     account each loaded (nil while loading).
    ///   - selectedID: the shown workspace; nil in the sample workspace.
    public init(workspaces: [LinearWorkspaceDirectory.Entry], selectedID: String?, isSampleSelected: Bool) {
        self.workspaces = workspaces.map { entry in
            let identity = entry.account.map(SidebarIdentity.init(account:))
            let loaded = identity.map { !$0.isPlaceholder } ?? false
            return Option(
                id: entry.id,
                name: loaded ? identity?.workspaceName ?? Self.unloadedName : Self.unloadedName,
                monogram: loaded ? identity?.monogram ?? "" : "",
                userName: entry.account.map { $0.name.isEmpty ? $0.displayName : $0.name },
                isSelected: !isSampleSelected && entry.id == selectedID
            )
        }
        self.isSampleSelected = isSampleSelected
    }
}
