import Foundation

/// When I last opened each pull request in LinUI, keyed by `PullRequestKey.id`.
///
/// GitHub's search API has no read state, so LinUI keeps its own. A mark is
/// never earlier than the pull request's `updatedAt` at the time it was
/// opened, so clock skew between GitHub and this Mac cannot leave a row
/// unread right after opening it.
public struct ReviewSeenMarks: Equatable, Sendable, Codable {
    public private(set) var marks: [String: Date]

    public init(marks: [String: Date] = [:]) {
        self.marks = marks
    }

    public func seenAt(_ key: PullRequestKey) -> Date? {
        marks[key.id]
    }

    public mutating func markSeen(_ pullRequest: ReviewPullRequest, at now: Date) {
        marks[pullRequest.id] = max(now, pullRequest.updatedAt, marks[pullRequest.id] ?? .distantPast)
    }

    /// Drops marks for pull requests that are no longer open, so the store
    /// does not grow forever.
    public mutating func prune(keeping keys: Set<PullRequestKey>) {
        let kept = Set(keys.map(\.id))
        marks = marks.filter { kept.contains($0.key) }
    }
}

/// Saves seen marks between launches. The app uses `UserDefaults`.
public protocol ReviewSeenStore: Sendable {
    func load() -> ReviewSeenMarks
    func save(_ marks: ReviewSeenMarks)
}

/// Stores seen marks as JSON under one `UserDefaults` key.
public struct UserDefaultsReviewSeenStore: ReviewSeenStore, @unchecked Sendable {
    public static let defaultKey = "reviews.seenMarks"

    // UserDefaults is thread-safe but not marked Sendable.
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = UserDefaultsReviewSeenStore.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> ReviewSeenMarks {
        guard let data = defaults.data(forKey: key),
              let marks = try? JSONDecoder().decode(ReviewSeenMarks.self, from: data)
        else {
            return ReviewSeenMarks()
        }
        return marks
    }

    public func save(_ marks: ReviewSeenMarks) {
        guard let data = try? JSONEncoder().encode(marks) else {
            return
        }
        defaults.set(data, forKey: key)
    }
}
