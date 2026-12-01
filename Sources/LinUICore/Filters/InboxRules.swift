import Foundation
import Observation

/// Saves the inbox rules in `UserDefaults`, together with the Linear user
/// they belong to.
///
/// The key starts with `LocalAccountData.accountKeyPrefix`, so sign-out
/// deletes the rules with the rest of the account's data. The stored user id
/// re-scopes them: when a different user signs in, they start from the
/// default rules instead of the previous user's.
public struct InboxRuleStore {
    public static let key = LocalAccountData.accountKeyPrefix + "inboxRules"

    /// What is written under `key`.
    public struct Snapshot: Equatable, Sendable, Codable {
        public var version: Int
        /// The Linear user id the rules belong to. Nil until the account is known.
        public var userID: String?
        public var rules: [InboxRule]
        /// Rows shown anyway, oldest first (see `InboxRules.exceptions`).
        public var exceptions: [String]

        public init(version: Int = 1, userID: String?, rules: [InboxRule], exceptions: [String] = []) {
            self.version = version
            self.userID = userID
            self.rules = rules
            self.exceptions = exceptions
        }

        /// Snapshots saved before exceptions existed have none.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            userID = try container.decodeIfPresent(String.self, forKey: .userID)
            rules = try container.decode([InboxRule].self, forKey: .rules)
            exceptions = try container.decodeIfPresent([String].self, forKey: .exceptions) ?? []
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Nil when nothing is saved or the saved value can't be read.
    public func load() -> Snapshot? {
        guard let data = defaults.data(forKey: Self.key) else {
            return nil
        }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    /// Other users' rules while their workspace isn't selected.
    public var stash: AccountStash<Snapshot> {
        AccountStash(defaults: defaults, key: Self.key)
    }

    public func save(_ snapshot: Snapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        defaults.set(data, forKey: Self.key)
    }
}

/// The signed-in account's inbox rules, in the order they apply.
///
/// `AppInbox` owns one, hands `rules` to the inbox controller, the Reviews
/// bucket and local notifications, and calls `claim(userID:)` once the
/// account is known and `reset()` on sign-out. The rule editor changes it
/// through the methods below, and every change is saved at once.
@MainActor
@Observable
public final class InboxRules {
    public private(set) var rules: [InboxRule]
    /// The Linear user the rules belong to. Nil before the account loads.
    public private(set) var userID: String?
    /// Rows the user chose to see anyway (Muted › Show anyway), oldest
    /// first: Linear notification ids and Reviews `ReviewRow.id`s. No rule
    /// applies to them; the rules still apply to every other row.
    public private(set) var shownAnyway: [String]

    /// Exceptions kept at most. The oldest go first; their rows are long
    /// gone from the inbox by then.
    public static let exceptionLimit = 500

    @ObservationIgnored private let store: InboxRuleStore
    @ObservationIgnored let now: @Sendable () -> Date
    /// Sleeps until the next rule expires, then deletes it.
    @ObservationIgnored private var expiryTask: Task<Void, Never>?

    /// - Parameter now: the clock rule expiry is checked against.
    public init(store: InboxRuleStore = InboxRuleStore(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
        let saved = store.load()
        rules = Self.withBuiltIns(saved?.rules ?? InboxRule.defaults)
        userID = saved?.userID
        shownAnyway = saved?.exceptions ?? []
        pruneExpired()
        scheduleExpiry()
    }

    /// `shownAnyway` as a set, for `InboxRuleEngine`.
    public var exceptions: Set<String> {
        Set(shownAnyway)
    }

    /// Shows one muted row in its inbox again, leaving the rule on for
    /// every other row: the one-off exception behind Show anyway.
    public func showAnyway(id: String) {
        guard !id.isEmpty, !shownAnyway.contains(id) else {
            return
        }
        shownAnyway.append(id)
        if shownAnyway.count > Self.exceptionLimit {
            shownAnyway.removeFirst(shownAnyway.count - Self.exceptionLimit)
        }
        save()
    }

    /// Ties the rules to the signed-in user. Rules saved before the account
    /// was known are kept and now belong to `userID`. Switching to another
    /// user (another workspace) puts the current rules in the stash and
    /// brings back that user's, or the defaults when there are none.
    public func claim(userID newUserID: String) {
        guard userID != newUserID else {
            return
        }
        if let previous = userID {
            let current = InboxRuleStore.Snapshot(userID: previous, rules: rules, exceptions: shownAnyway)
            store.stash.put(current, for: previous)
            let stashed = store.stash.take(for: newUserID)
            rules = stashed.map { Self.withBuiltIns($0.rules) } ?? InboxRule.defaults
            shownAnyway = stashed?.exceptions ?? []
        }
        userID = newUserID
        removeExpired()
        save()
    }

    /// Back to the defaults in memory after sign-out. Sign-out already
    /// deleted the saved rules (`LocalAccountData`), so nothing is written.
    public func reset() {
        rules = InboxRule.defaults
        userID = nil
        shownAnyway = []
        scheduleExpiry()
    }

    /// Deletes rules whose `expiresAt` has passed, so a project muted for
    /// an hour unmutes on its own. Runs at launch, when a rule expires, and
    /// on every poll, which also covers a Mac that slept through the expiry.
    public func pruneExpired() {
        if removeExpired() {
            save()
        }
    }

    @discardableResult
    private func removeExpired() -> Bool {
        let date = now()
        let count = rules.count
        rules.removeAll { !$0.isBuiltIn && $0.isExpired(at: date) }
        return rules.count != count
    }

    /// The earliest `expiresAt` still ahead.
    public var nextExpiry: Date? {
        rules.filter { !$0.isBuiltIn }.compactMap(\.expiresAt).min()
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        guard let next = nextExpiry else {
            expiryTask = nil
            return
        }
        let wait = max(next.timeIntervalSince(now()), 0)
        expiryTask = Task { [weak self] in
            // Slack for a clock that reads a hair early on wake-up.
            try? await Task.sleep(for: .seconds(wait + 0.05))
            guard !Task.isCancelled, let self else {
                return
            }
            if removeExpired() {
                save()
            } else {
                scheduleExpiry()
            }
        }
    }

    public func rule(id: InboxRule.ID) -> InboxRule? {
        rules.first { $0.id == id }
    }

    /// Adds a rule at the end, where it applies after the others.
    public func add(_ rule: InboxRule) {
        guard rules.allSatisfy({ $0.id != rule.id }) else {
            update(rule)
            return
        }
        rules.append(rule)
        save()
    }

    /// Replaces the rule with the same id, keeping its place.
    public func update(_ rule: InboxRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }), rules[index] != rule else {
            return
        }
        rules[index] = rule
        save()
    }

    public func setEnabled(_ enabled: Bool, id: InboxRule.ID) {
        guard var rule = rule(id: id) else {
            return
        }
        rule.isEnabled = enabled
        update(rule)
    }

    /// Deletes a rule. Built-in rules can only be turned off.
    public func delete(id: InboxRule.ID) {
        guard let index = rules.firstIndex(where: { $0.id == id }), !rules[index].isBuiltIn else {
            return
        }
        rules.remove(at: index)
        save()
    }

    /// Moves rules like `List`'s `onMove`: `offsets` are the rows to move,
    /// `destination` the index to insert before, in the list before the move.
    public func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let valid = offsets.filter { rules.indices.contains($0) }
        guard !valid.isEmpty else {
            return
        }
        let moving = valid.map { rules[$0] }
        let before = valid.count(where: { $0 < destination })
        var remaining = rules
        for index in valid.sorted(by: >) {
            remaining.remove(at: index)
        }
        let insertAt = min(max(destination - before, 0), remaining.count)
        remaining.insert(contentsOf: moving, at: insertAt)
        guard remaining != rules else {
            return
        }
        rules = remaining
        save()
    }

    /// Moves a rule one place up (`-1`) or down (`1`), for menus and buttons.
    public func move(id: InboxRule.ID, by step: Int) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else {
            return
        }
        let target = index + step
        guard rules.indices.contains(target) else {
            return
        }
        rules.swapAt(index, target)
        save()
    }

    /// Puts a built-in rule back the way LinUI ships it, in the same place.
    public func restoreBuiltIn(id: InboxRule.ID) {
        guard let shipped = InboxRule.builtIns.first(where: { $0.id == id }) else {
            return
        }
        update(shipped)
    }

    private func save() {
        store.save(InboxRuleStore.Snapshot(userID: userID, rules: rules, exceptions: shownAnyway))
        scheduleExpiry()
    }

    /// Built-in rules missing from saved rules (a build that added one) go
    /// first, so they apply before the user's own.
    private static func withBuiltIns(_ rules: [InboxRule]) -> [InboxRule] {
        let missing = InboxRule.builtIns.filter { builtIn in !rules.contains { $0.id == builtIn.id } }
        return missing + rules
    }
}
