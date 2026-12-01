import Foundation

/// Which Linear workspaces the switcher lists, in order, with the account
/// each last loaded, and which one is selected. Kept in `UserDefaults` so
/// the switcher can name every workspace before the network answers.
///
/// The tokens are in the Keychain (`LinearWorkspaceGrants`), which decides
/// which workspaces are signed in; entries without a Keychain item are
/// dropped at launch. The key starts with `LocalAccountData.accountKeyPrefix`,
/// so signing out of every workspace deletes it.
public struct LinearWorkspaceDirectory: Equatable, Sendable, Codable {
    public static let key = LocalAccountData.accountKeyPrefix + "linearWorkspaces"

    public struct Entry: Equatable, Sendable, Codable {
        public var id: String
        public var account: LinearAccount?

        public init(id: String, account: LinearAccount?) {
            self.id = id
            self.account = account
        }
    }

    public var entries: [Entry]
    public var selectedID: String?

    public init(entries: [Entry] = [], selectedID: String? = nil) {
        self.entries = entries
        self.selectedID = selectedID
    }

    /// Empty when nothing is saved or the saved value can't be read.
    public static func load(from defaults: UserDefaults) -> LinearWorkspaceDirectory {
        guard let data = defaults.data(forKey: key),
              let directory = try? JSONDecoder().decode(LinearWorkspaceDirectory.self, from: data)
        else {
            return LinearWorkspaceDirectory()
        }
        return directory
    }

    public func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else {
            return
        }
        defaults.set(data, forKey: Self.key)
    }
}
