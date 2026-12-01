import Foundation

/// Per-user data of a workspace that isn't selected right now, such as its
/// inbox rules or agent settings.
///
/// The selected user's copy lives under the store's own key. When another
/// workspace's user claims the store, the current copy is put here under
/// `<key>.<user id>` and that user's copy, if any, is taken back, so
/// switching workspaces never resets another workspace's settings. The keys
/// keep the store's `account.` prefix, so signing out of everything deletes
/// them with the rest of the account data.
public struct AccountStash<Value: Codable> {
    private let defaults: UserDefaults?
    private let key: String

    /// - Parameter defaults: nil keeps nothing (tests).
    public init(defaults: UserDefaults?, key: String) {
        self.defaults = defaults
        self.key = key
    }

    public func key(for userID: String) -> String {
        "\(key).\(userID)"
    }

    /// Keeps `value` for `userID` until it is taken back.
    public func put(_ value: Value, for userID: String) {
        guard let defaults, let data = try? JSONEncoder().encode(value) else {
            return
        }
        defaults.set(data, forKey: key(for: userID))
    }

    /// The copy kept for `userID`, removed from the stash. Nil when there is
    /// none or it can't be read.
    public func take(for userID: String) -> Value? {
        guard let defaults, let data = defaults.data(forKey: key(for: userID)) else {
            return nil
        }
        defaults.removeObject(forKey: key(for: userID))
        return try? JSONDecoder().decode(Value.self, from: data)
    }
}
