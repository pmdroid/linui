import Foundation
import LinUICore

/// What a stored Guide is for: one pull request at one head commit, made
/// with one version of the Guide schema. A new push or a schema change is a
/// different key, so a Guide is never shown for code it wasn't made from.
public struct GuideCacheKey: Hashable, Sendable, CustomStringConvertible {
    public var pullRequest: PullRequestKey
    public var headSHA: String
    public var schemaVersion: Int

    public init(pullRequest: PullRequestKey, headSHA: String, schemaVersion: Int = GuideSchema.version) {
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

    /// The start of every file name for `pullRequest`: `owner~repo~number~`.
    public static func filePrefix(for pullRequest: PullRequestKey) -> String {
        [pullRequest.owner, pullRequest.repo, String(
            pullRequest.number
        )].map(safe).joined(separator: "~") + "~"
    }

    public var description: String {
        "\(pullRequest)@\(headSHA.prefix(12)) v\(schemaVersion)"
    }

    /// The key a review suggestion is stored under: the same pull request
    /// and head as the Guide, with the suggestion schema's version.
    public static func suggestion(pullRequest: PullRequestKey, headSHA: String) -> GuideCacheKey {
        GuideCacheKey(
            pullRequest: pullRequest,
            headSHA: headSHA,
            schemaVersion: ReviewSuggestionSchema.version
        )
    }

    /// `owner~repo~number~sha~vN.suggestion.json`, next to the Guide's file.
    /// Guide lookups (`latest`) only match `~vN.json`, so they never read one.
    public var suggestionFileName: String {
        String(fileName.dropLast(".json".count)) + ".suggestion.json"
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
    public var key: GuideCacheKey
    public var savedAt: Date

    public init(suggestion: ReviewSuggestion, key: GuideCacheKey, savedAt: Date) {
        self.suggestion = suggestion
        self.key = key
        self.savedAt = savedAt
    }
}

/// A Guide the store holds, with what it was made for and when it was saved.
public struct StoredGuide: Equatable, Sendable {
    public var guide: Guide
    public var key: GuideCacheKey
    public var savedAt: Date

    public init(guide: Guide, key: GuideCacheKey, savedAt: Date) {
        self.guide = guide
        self.key = key
        self.savedAt = savedAt
    }
}

/// Keeps validated Guides by `GuideCacheKey`. A store is a cache: reads that
/// fail return nil and writes that fail are dropped, and the caller makes
/// the Guide again. Only validated Guides go in, so a failed generation
/// never replaces a stored one.
public protocol GuideStore: Sendable {
    /// The Guide stored for exactly `key`.
    func entry(for key: GuideCacheKey) async -> StoredGuide?
    /// The newest Guide stored for `pullRequest` at any head commit, with
    /// `schemaVersion`. When the head moved, this is the Guide of an older
    /// push, which the Guide tab shows as out of date.
    func latest(for pullRequest: PullRequestKey, schemaVersion: Int) async -> StoredGuide?
    /// Stores `guide` under `key`, replacing what was there.
    func save(_ guide: Guide, for key: GuideCacheKey) async
    /// The review suggestion stored for exactly `key`
    /// (`GuideCacheKey.suggestion(pullRequest:headSHA:)`). Suggestions live
    /// next to the Guides, per pull request and head, and are only ever
    /// read for the current head.
    func suggestion(for key: GuideCacheKey) async -> StoredReviewSuggestion?
    /// Stores a validated suggestion under `key`, replacing what was there.
    func saveSuggestion(_ suggestion: ReviewSuggestion, for key: GuideCacheKey) async
}

public extension GuideStore {
    func guide(for key: GuideCacheKey) async -> Guide? {
        await entry(for: key)?.guide
    }

    func latest(for pullRequest: PullRequestKey) async -> StoredGuide? {
        await latest(for: pullRequest, schemaVersion: GuideSchema.version)
    }
}

/// Guides for this run only. For tests, previews and as a fallback.
public actor InMemoryGuideStore: GuideStore {
    private var entries: [GuideCacheKey: StoredGuide] = [:]
    private var suggestions: [GuideCacheKey: StoredReviewSuggestion] = [:]
    /// `saveSuggestion` calls so far, for tests.
    public private(set) var suggestionSaveCount = 0
    /// Save order, so `latest` is exact when saves share a time.
    private var order: [GuideCacheKey: Int] = [:]
    private var saves = 0
    /// `save` calls so far, for tests.
    public private(set) var saveCount = 0
    private let now: @Sendable () -> Date

    public init(_ guides: [GuideCacheKey: Guide] = [:], now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
        for (key, guide) in guides.sorted(by: { $0.key.headSHA < $1.key.headSHA }) {
            saves += 1
            entries[key] = StoredGuide(guide: guide, key: key, savedAt: now())
            order[key] = saves
        }
    }

    public func entry(for key: GuideCacheKey) -> StoredGuide? {
        entries[key]
    }

    public func latest(for pullRequest: PullRequestKey, schemaVersion: Int) -> StoredGuide? {
        entries.values
            .filter { $0.key.pullRequest == pullRequest && $0.key.schemaVersion == schemaVersion }
            .max { ($0.savedAt, order[$0.key] ?? 0) < ($1.savedAt, order[$1.key] ?? 0) }
    }

    public func save(_ guide: Guide, for key: GuideCacheKey) {
        saves += 1
        saveCount += 1
        entries[key] = StoredGuide(guide: guide, key: key, savedAt: now())
        order[key] = saves
    }

    public func suggestion(for key: GuideCacheKey) -> StoredReviewSuggestion? {
        suggestions[key]
    }

    public func saveSuggestion(_ suggestion: ReviewSuggestion, for key: GuideCacheKey) {
        suggestionSaveCount += 1
        suggestions[key] = StoredReviewSuggestion(suggestion: suggestion, key: key, savedAt: now())
    }

    public var count: Int {
        entries.count
    }
}

/// One JSON file per Guide in `directory`. The app uses
/// `Caches/<bundle id>/Guides`, which sign-out deletes with the rest of the
/// account's local data (`LocalAccountData`), and which macOS may clear when
/// disk space runs low. A file's modification date is when it was saved.
public actor FileGuideStore: GuideStore {
    public nonisolated let directory: URL
    private let now: @Sendable () -> Date

    public init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
    }

    /// `Caches/<bundle id>/Guides`, or nil without a Caches folder.
    public static func standard(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        fileManager: FileManager = .default
    ) -> FileGuideStore? {
        guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let bundleID = bundleIdentifier ?? LocalAccountData.fallbackBundleIdentifier
        return FileGuideStore(directory: caches
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("Guides", isDirectory: true))
    }

    public nonisolated func url(for key: GuideCacheKey) -> URL {
        directory.appendingPathComponent(key.fileName, isDirectory: false)
    }

    /// Nil when there is no file, it can't be read, or it holds a Guide of
    /// another schema version.
    public func entry(for key: GuideCacheKey) -> StoredGuide? {
        read(url(for: key), key: key)
    }

    public func latest(for pullRequest: PullRequestKey, schemaVersion: Int) -> StoredGuide? {
        let prefix = GuideCacheKey.filePrefix(for: pullRequest)
        let suffix = "~v\(schemaVersion).json"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return nil
        }
        let found = names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(suffix) }.compactMap { name in
            let head = String(name.dropFirst(prefix.count).dropLast(suffix.count))
            let key = GuideCacheKey(pullRequest: pullRequest, headSHA: head, schemaVersion: schemaVersion)
            return read(directory.appendingPathComponent(name, isDirectory: false), key: key)
        }
        return found.max { ($0.savedAt, $0.key.headSHA) < ($1.savedAt, $1.key.headSHA) }
    }

    public func save(_ guide: Guide, for key: GuideCacheKey) {
        guard let data = try? JSONEncoder().encode(guide) else {
            return
        }
        write(data, to: url(for: key))
    }

    public nonisolated func suggestionURL(for key: GuideCacheKey) -> URL {
        directory.appendingPathComponent(key.suggestionFileName, isDirectory: false)
    }

    /// Nil when there is no file, it can't be read, or it holds another
    /// schema version.
    public func suggestion(for key: GuideCacheKey) -> StoredReviewSuggestion? {
        let url = suggestionURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let suggestion = try? JSONDecoder().decode(ReviewSuggestion.self, from: data),
              suggestion.schemaVersion == key.schemaVersion
        else {
            return nil
        }
        return StoredReviewSuggestion(suggestion: suggestion, key: key, savedAt: modificationDate(url))
    }

    public func saveSuggestion(_ suggestion: ReviewSuggestion, for key: GuideCacheKey) {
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

    private func read(_ url: URL, key: GuideCacheKey) -> StoredGuide? {
        guard let data = try? Data(contentsOf: url),
              let guide = try? JSONDecoder().decode(Guide.self, from: data),
              guide.schemaVersion == key.schemaVersion
        else {
            return nil
        }
        return StoredGuide(guide: guide, key: key, savedAt: modificationDate(url))
    }
}
