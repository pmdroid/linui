import Foundation

/// Persists notification preferences and the delivered-notification ledger in
/// `UserDefaults`, so a relaunch does not alert rows that were already alerted.
public struct NotificationStateStore {
    static let preferencesKey = "notifications.preferences"
    static let ledgerKey = "notifications.ledger"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadPreferences() -> NotificationPreferences {
        load(NotificationPreferences.self, key: Self.preferencesKey) ?? .standard
    }

    public func savePreferences(_ preferences: NotificationPreferences) {
        save(preferences, key: Self.preferencesKey)
    }

    /// An unreadable ledger starts over with a fresh baseline: a silent first
    /// poll is better than replaying the whole inbox as banners.
    public func loadLedger() -> NotificationLedger {
        load(NotificationLedger.self, key: Self.ledgerKey) ?? .empty
    }

    public func saveLedger(_ ledger: NotificationLedger) {
        save(ledger, key: Self.ledgerKey)
    }

    private func load<Value: Decodable>(_: Value.Type, key: String) -> Value? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private func save(_ value: some Encodable, key: String) {
        guard let data = try? JSONEncoder().encode(value) else {
            return
        }
        defaults.set(data, forKey: key)
    }
}
