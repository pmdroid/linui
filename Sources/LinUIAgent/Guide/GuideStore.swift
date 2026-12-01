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

    public var description: String {
        "\(pullRequest)@\(headSHA.prefix(12)) v\(schemaVersion)"
    }

    private static func safe(_ part: String) -> String {
        String(part.lowercased().map { character in
            character.isASCII && (character.isLetter || character.isNumber || "-_.".contains(character))
                ? character : "_"
        })
    }
}

/// Keeps validated Guides by `GuideCacheKey`. A store is a cache: reads that
/// fail return nil and writes that fail are dropped, and the caller makes
/// the Guide again.
public protocol GuideStore: Sendable {
    func guide(for key: GuideCacheKey) async -> Guide?
    func save(_ guide: Guide, for key: GuideCacheKey) async
}

/// Guides for this run only. For tests, previews and as a fallback.
public actor InMemoryGuideStore: GuideStore {
    private var guides: [GuideCacheKey: Guide]

    public init(_ guides: [GuideCacheKey: Guide] = [:]) {
        self.guides = guides
    }

    public func guide(for key: GuideCacheKey) -> Guide? {
        guides[key]
    }

    public func save(_ guide: Guide, for key: GuideCacheKey) {
        guides[key] = guide
    }

    public var count: Int {
        guides.count
    }
}

/// One JSON file per Guide in `directory`. The app uses
/// `Caches/<bundle id>/Guides`, which sign-out deletes with the rest of the
/// account's local data (`LocalAccountData`), and which macOS may clear when
/// disk space runs low.
public actor FileGuideStore: GuideStore {
    public nonisolated let directory: URL

    public init(directory: URL) {
        self.directory = directory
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
    public func guide(for key: GuideCacheKey) -> Guide? {
        guard let data = try? Data(contentsOf: url(for: key)),
              let guide = try? JSONDecoder().decode(Guide.self, from: data),
              guide.schemaVersion == key.schemaVersion
        else {
            return nil
        }
        return guide
    }

    public func save(_ guide: Guide, for key: GuideCacheKey) {
        guard let data = try? JSONEncoder().encode(guide) else {
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(for: key), options: .atomic)
    }
}
