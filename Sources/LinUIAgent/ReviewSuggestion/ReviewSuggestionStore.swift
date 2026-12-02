import Foundation
import LinUICore

/// The pull request, head commit, and output schema version for a cached suggestion.
public struct ReviewSuggestionCacheKey: Hashable, Sendable {
    public var pullRequest: PullRequestKey
    public var headSHA: String
    public var schemaVersion: Int

    public init(
        pullRequest: PullRequestKey,
        headSHA: String,
        schemaVersion: Int = ReviewSuggestionSchema.version
    ) {
        self.pullRequest = pullRequest
        self.headSHA = headSHA
        self.schemaVersion = schemaVersion
    }

    /// `owner~repo~number~sha~vN.json`, lowercased, with anything but
    /// letters, digits, `-`, `_` and `.` replaced by `_`.
    public var fileName: String {
        let raw = [
            pullRequest.owner, pullRequest.repo, String(pullRequest.number), headSHA, "v\(schemaVersion)",
        ]
        .map(Self.safe)
        .joined(separator: "~")
        return raw + ".json"
    }

    private static func safe(_ part: String) -> String {
        String(part.lowercased().map { character in
            character.isASCII && (character.isLetter || character.isNumber || "-_.".contains(character))
                ? character : "_"
        })
    }
}

/// A review suggestion the store holds, with its key and when it was saved.
public struct StoredReviewSuggestion: Equatable, Sendable {
    public var suggestion: ReviewSuggestion
    public var key: ReviewSuggestionCacheKey
    public var savedAt: Date

    public init(suggestion: ReviewSuggestion, key: ReviewSuggestionCacheKey, savedAt: Date) {
        self.suggestion = suggestion
        self.key = key
        self.savedAt = savedAt
    }
}

public protocol ReviewSuggestionStore: Sendable {
    func suggestion(for key: ReviewSuggestionCacheKey) async -> StoredReviewSuggestion?
    func saveSuggestion(_ suggestion: ReviewSuggestion, for key: ReviewSuggestionCacheKey) async
}

public actor InMemoryReviewSuggestionStore: ReviewSuggestionStore {
    private var suggestions: [ReviewSuggestionCacheKey: StoredReviewSuggestion] = [:]
    public private(set) var suggestionSaveCount = 0

    public init() {}

    public func suggestion(for key: ReviewSuggestionCacheKey) -> StoredReviewSuggestion? {
        suggestions[key]
    }

    public func saveSuggestion(_ suggestion: ReviewSuggestion, for key: ReviewSuggestionCacheKey) {
        suggestionSaveCount += 1
        suggestions[key] = StoredReviewSuggestion(suggestion: suggestion, key: key, savedAt: Date())
    }
}

public actor FileReviewSuggestionStore: ReviewSuggestionStore {
    public nonisolated let directory: URL
    private let now: @Sendable () -> Date

    public init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
    }

    /// `Caches/<bundle id>/ReviewSuggestions`, or nil without a Caches folder.
    public static func standard(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        fileManager: FileManager = .default
    ) -> FileReviewSuggestionStore? {
        guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let bundleID = bundleIdentifier ?? LocalAccountData.fallbackBundleIdentifier
        return FileReviewSuggestionStore(directory: caches
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("ReviewSuggestions", isDirectory: true))
    }

    public nonisolated func suggestionURL(for key: ReviewSuggestionCacheKey) -> URL {
        directory.appendingPathComponent(key.fileName, isDirectory: false)
    }

    /// Nil when there is no file, it can't be read, or it holds another
    /// schema version.
    public func suggestion(for key: ReviewSuggestionCacheKey) -> StoredReviewSuggestion? {
        let url = suggestionURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let suggestion = try? JSONDecoder().decode(ReviewSuggestion.self, from: data),
              suggestion.schemaVersion == key.schemaVersion
        else {
            return nil
        }
        return StoredReviewSuggestion(suggestion: suggestion, key: key, savedAt: modificationDate(url))
    }

    public func saveSuggestion(_ suggestion: ReviewSuggestion, for key: ReviewSuggestionCacheKey) {
        guard let data = try? JSONEncoder().encode(suggestion) else {
            return
        }
        write(data, to: suggestionURL(for: key))
    }

    private func write(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: url.path)
    }

    private func modificationDate(_ url: URL) -> Date {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.modificationDate] as? Date ?? .distantPast
    }
}
