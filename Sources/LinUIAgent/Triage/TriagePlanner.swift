import Foundation
import LinUICore

/// Decides which rows go to the agent and in which batches.
///
/// A row is triaged when it is unread, no mute or archive rule hides it, and
/// the agent hasn't looked at this revision (`InboxItem.revision`, Linear's
/// `updatedAt`) yet, or the user dismissed that revision. The newest rows go
/// first, at most `maxPerRun` per run, `batchSize` per prompt, so a 50-row
/// inbox is a handful of prompts to one agent process, not 50 processes.
public struct TriagePlanner: Equatable, Sendable {
    public var batchSize: Int
    public var maxPerRun: Int
    /// Pause between two prompts of the same run.
    public var batchSpacing: Duration
    /// How long triage waits after a failed prompt before trying again.
    public var failureBackoff: Duration

    public init(
        batchSize: Int = 8,
        maxPerRun: Int = 40,
        batchSpacing: Duration = .seconds(2),
        failureBackoff: Duration = .seconds(300)
    ) {
        self.batchSize = max(1, batchSize)
        self.maxPerRun = max(1, maxPerRun)
        self.batchSpacing = batchSpacing
        self.failureBackoff = failureBackoff
    }

    /// Rows to triage now, newest first.
    /// - Parameters:
    ///   - hidden: rows a rule hides, archives or silences; never sent.
    ///   - seen: notification id → the revision the agent already answered
    ///     for, or the user dismissed.
    ///   - inFlight: rows a running prompt already carries.
    public func candidates(
        in items: [InboxItem],
        hidden: Set<String>,
        seen: [String: Date],
        inFlight: Set<String> = []
    ) -> [InboxItem] {
        let due = items.filter { item in
            item.isUnread && !hidden.contains(item.id) && !inFlight.contains(item.id)
                && seen[item.id] != item.revision
        }
        let newestFirst = due.sorted { $0.createdAt > $1.createdAt }
        return Array(newestFirst.prefix(maxPerRun))
    }

    public func batches<Element>(_ rows: [Element]) -> [[Element]] {
        stride(from: 0, to: rows.count, by: batchSize).map { start in
            Array(rows[start ..< min(start + batchSize, rows.count)])
        }
    }
}

/// What triage remembers about one row.
public struct TriageRecord: Equatable, Sendable, Codable {
    public var revision: Date
    /// Nil after the user dismissed the suggestion or applied its last action.
    public var suggestion: TriageSuggestion?

    public init(revision: Date, suggestion: TriageSuggestion?) {
        self.revision = revision
        self.suggestion = suggestion
    }
}

/// Keeps triage results for the signed-in user in `UserDefaults`, so a
/// relaunch doesn't send the same rows to the agent again. The key starts
/// with `LocalAccountData.accountKeyPrefix`, so sign-out deletes it. Without
/// `defaults` (the sample workspace, tests) it keeps nothing.
public struct TriageMemory {
    public static let key = LocalAccountData.accountKeyPrefix + "triage"

    private struct Snapshot: Codable {
        var version = 1
        var userID: String?
        var records: [String: TriageRecord]
    }

    private let defaults: UserDefaults?

    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    public func load(userID: String?) -> [String: TriageRecord] {
        guard let data = defaults?.data(forKey: Self.key),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.userID == userID
        else {
            return [:]
        }
        return snapshot.records
    }

    public func save(_ records: [String: TriageRecord], userID: String?) {
        guard let defaults,
              let data = try? JSONEncoder().encode(Snapshot(userID: userID, records: records))
        else {
            return
        }
        defaults.set(data, forKey: Self.key)
    }
}
