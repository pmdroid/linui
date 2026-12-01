import Foundation
import Observation

/// Keeps what `MuteRuleSuggester` learned in `UserDefaults`, with the Linear
/// user it belongs to. The key starts with `LocalAccountData.accountKeyPrefix`,
/// so sign-out deletes it. Without `defaults` (tests) it keeps nothing.
public struct MuteRuleSuggestionStore {
    public static let key = LocalAccountData.accountKeyPrefix + "ruleSuggestions"

    public struct Snapshot: Equatable, Sendable, Codable {
        public var version: Int
        public var userID: String?
        public var signals: [MuteRuleSignal]
        /// Pattern keys the user already accepted or declined.
        public var settled: [String]

        public init(version: Int = 1, userID: String?, signals: [MuteRuleSignal], settled: [String]) {
            self.version = version
            self.userID = userID
            self.signals = signals
            self.settled = settled
        }
    }

    private let defaults: UserDefaults?

    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    public func load() -> Snapshot? {
        guard let data = defaults?.data(forKey: Self.key) else {
            return nil
        }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    public func save(_ snapshot: Snapshot) {
        guard let defaults, let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        defaults.set(data, forKey: Self.key)
    }

    /// What was learned for other users while their workspace isn't selected.
    public var stash: AccountStash<Snapshot> {
        AccountStash(defaults: defaults, key: Self.key)
    }
}

/// Learns from what the user archives or ignores and offers a mute rule for
/// it: "Hide these from now on?"
///
/// It only ever offers. A rule is added in exactly one place, `accept`, which
/// the offer's Hide button calls; declining or ignoring the offer leaves the
/// rules alone. A pattern the user answered is not offered again.
///
/// A pattern is one kind of notification from one project, team or actor
/// (`MuteRulePattern`). Once `threshold` rows of it about different issues
/// were archived or ignored within `window`, it is offered, unless an enabled
/// rule already hides such rows.
@MainActor
@Observable
public final class MuteRuleSuggester {
    public static let defaultThreshold = 3
    public static let defaultWindow: TimeInterval = 14 * 24 * 60 * 60
    static let signalLimit = 200
    static let settledLimit = 200

    /// The rule waiting for the user's yes or no.
    public private(set) var offer: MuteRuleOffer?
    public private(set) var userID: String?
    /// Archived and ignored rows, oldest first.
    public private(set) var signals: [MuteRuleSignal]
    /// Pattern keys the user accepted or declined, oldest first.
    public private(set) var settled: [String]

    @ObservationIgnored private let rules: InboxRules
    @ObservationIgnored private let store: MuteRuleSuggestionStore
    @ObservationIgnored private let threshold: Int
    @ObservationIgnored private let window: TimeInterval
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(
        rules: InboxRules,
        store: MuteRuleSuggestionStore = MuteRuleSuggestionStore(defaults: nil),
        threshold: Int = MuteRuleSuggester.defaultThreshold,
        window: TimeInterval = MuteRuleSuggester.defaultWindow,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.rules = rules
        self.store = store
        self.threshold = max(1, threshold)
        self.window = window
        self.now = now
        let saved = store.load()
        userID = saved?.userID
        signals = saved?.signals ?? []
        settled = saved?.settled ?? []
    }

    // MARK: Account

    /// Ties what was learned to `newUserID`. Anything learned before the
    /// account was known is dropped. What was learned for another user
    /// (another workspace) is stashed, and `newUserID`'s comes back.
    public func claim(userID newUserID: String) {
        guard userID != newUserID else {
            return
        }
        if let previous = userID {
            store.stash.put(
                MuteRuleSuggestionStore.Snapshot(userID: previous, signals: signals, settled: settled),
                for: previous
            )
        }
        let stashed = store.stash.take(for: newUserID)
        signals = stashed?.signals ?? []
        settled = stashed?.settled ?? []
        offer = nil
        userID = newUserID
        save()
    }

    /// Forgets everything in memory after sign-out; sign-out already deleted the saved copy.
    public func reset() {
        signals = []
        settled = []
        offer = nil
        userID = nil
    }

    // MARK: Learning

    /// The user archived `items`, or confirmed an action on a suggestion
    /// that marked them Ignore. May set `offer`; never changes a rule.
    public func record(_ items: [InboxItem], as action: MuteRuleSignal.Action) {
        let date = now()
        var changed = false
        for item in items {
            let patterns = MuteRulePattern.candidates(for: item)
            guard !patterns.isEmpty else {
                continue
            }
            signals.removeAll { $0.itemID == item.id }
            signals.append(MuteRuleSignal(
                itemID: item.id,
                subjectKey: item.issueID ?? item.id,
                patterns: patterns,
                action: action,
                date: date
            ))
            changed = true
        }
        guard changed else {
            return
        }
        prune()
        save()
        evaluate()
    }

    /// The rows came back (undo, or the archive failed): they no longer count.
    public func forget(itemIDs: [String]) {
        let ids = Set(itemIDs)
        guard signals.contains(where: { ids.contains($0.itemID) }) else {
            return
        }
        signals.removeAll { ids.contains($0.itemID) }
        save()
        if let offer, case .repeated = offer.origin, count(of: offer.pattern) < threshold {
            self.offer = nil
            evaluate()
        }
    }

    /// Offers a rule for rows like `item`, because the user asked from an
    /// agent suggestion that marked it Ignore. Replaces any waiting offer.
    @discardableResult
    public func propose(for item: InboxItem) -> MuteRuleOffer? {
        guard let pattern = MuteRulePattern.candidates(for: item).first else {
            return nil
        }
        let proposal = MuteRuleOffer(pattern: pattern, origin: .agent(itemTitle: item.title))
        offer = proposal
        return proposal
    }

    /// Whether `propose(for:)` has a rule to offer for `item`.
    public func canPropose(for item: InboxItem) -> Bool {
        !MuteRulePattern.candidates(for: item).isEmpty
    }

    // MARK: Answering

    /// The user chose Hide: adds the offered mute rule and returns it. This
    /// is the only place a suggestion becomes a rule. Pass the offer the user
    /// saw; nothing happens without one.
    @discardableResult
    public func accept(_ picked: MuteRuleOffer? = nil) -> InboxRule? {
        guard let answered = picked ?? offer else {
            return nil
        }
        let rule = answered.makeRule()
        rules.add(rule)
        settle(answered)
        return rule
    }

    /// The user said no: the rules stay as they are, and this pattern isn't
    /// offered again.
    public func decline(_ picked: MuteRuleOffer? = nil) {
        guard let answered = picked ?? offer else {
            return
        }
        settle(answered)
    }

    // MARK: Private

    /// Remembers the answer and drops the rows that led to it, so the same
    /// archives don't immediately offer a broader rule.
    private func settle(_ answered: MuteRuleOffer) {
        let key = answered.pattern.key
        if !settled.contains(key) {
            settled.append(key)
            if settled.count > Self.settledLimit {
                settled.removeFirst(settled.count - Self.settledLimit)
            }
        }
        signals.removeAll { signal in signal.patterns.contains { $0.key == key } }
        if offer?.id == answered.id {
            offer = nil
        }
        save()
        evaluate()
    }

    /// Sets `offer` to the first pattern that reached the threshold, looking
    /// at the newest rows first and at each row's preferred pattern first.
    private func evaluate() {
        guard offer == nil else {
            return
        }
        let enabled = rules.rules.filter(\.isEnabled)
        var checked = Set<String>()
        for signal in signals.reversed() {
            for pattern in signal.patterns where checked.insert(pattern.key).inserted {
                guard !settled.contains(pattern.key),
                      InboxRuleEngine.firstMatch(pattern.subject, rules: enabled) == nil
                else {
                    continue
                }
                let matching = signals.filter { $0.patterns.contains { $0.key == pattern.key } }
                let count = Set(matching.map(\.subjectKey)).count
                if count >= threshold {
                    offer = MuteRuleOffer(
                        pattern: pattern,
                        origin: .repeated(count: count, actions: Set(matching.map(\.action)))
                    )
                    return
                }
            }
        }
    }

    private func count(of pattern: MuteRulePattern) -> Int {
        Set(signals.filter { $0.patterns.contains { $0.key == pattern.key } }.map(\.subjectKey)).count
    }

    private func prune() {
        let cutoff = now().addingTimeInterval(-window)
        signals.removeAll { $0.date < cutoff }
        if signals.count > Self.signalLimit {
            signals.removeFirst(signals.count - Self.signalLimit)
        }
    }

    private func save() {
        store.save(MuteRuleSuggestionStore.Snapshot(userID: userID, signals: signals, settled: settled))
    }
}
