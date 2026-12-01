import Foundation

/// Identifies one file's diff at one revision. Use something that changes
/// whenever the patch can change, e.g. `"\(baseSHA)...\(headSHA)"`.
public struct HighlightKey: Hashable, Sendable {
    public var revision: String
    public var path: String

    public init(revision: String, path: String) {
        self.revision = revision
        self.path = path
    }
}

public struct HighlightedDiff: Equatable, Sendable {
    public var language: SyntaxLanguage
    /// One entry per input `DiffSourceLine`, in the same order.
    public var lines: [HighlightedLine]

    public init(language: SyntaxLanguage, lines: [HighlightedLine]) {
        self.language = language
        self.lines = lines
    }
}

/// Highlights diffs off the caller's actor and keeps the most recently used
/// results. Concurrent requests for the same key share one highlighting pass.
public actor HighlightCache {
    public let capacity: Int
    private var entries: [HighlightKey: Entry] = [:]
    private var recency: [HighlightKey] = []
    private var inFlight: [HighlightKey: Pending] = [:]
    /// Highlighting passes started, for tests and diagnostics.
    public private(set) var passes = 0

    private struct Entry {
        var fingerprint: Int
        var diff: HighlightedDiff
    }

    private struct Pending {
        var fingerprint: Int
        var task: Task<HighlightedDiff, Never>
    }

    public init(capacity: Int = 64) {
        self.capacity = max(1, capacity)
    }

    /// The cached result for `key`, if any, without highlighting anything.
    public func cached(_ key: HighlightKey) -> HighlightedDiff? {
        guard let entry = entries[key] else {
            return nil
        }
        touch(key)
        return entry.diff
    }

    /// Returns highlighted lines for `lines`, computing them on a background
    /// task the first time. The language comes from `key.path`. If the same
    /// key arrives with different lines, the entry is recomputed.
    public func highlight(_ lines: [DiffSourceLine], for key: HighlightKey) async -> HighlightedDiff {
        let fingerprint = Self.fingerprint(lines)
        if let entry = entries[key], entry.fingerprint == fingerprint {
            touch(key)
            return entry.diff
        }
        if let pending = inFlight[key], pending.fingerprint == fingerprint {
            return await pending.task.value
        }
        passes += 1
        let language = SyntaxLanguage.detect(path: key.path)
        let task = Task.detached(priority: .userInitiated) {
            HighlightedDiff(language: language, lines: DiffHighlighter.highlight(lines, language: language))
        }
        inFlight[key] = Pending(fingerprint: fingerprint, task: task)
        let diff = await task.value
        // A newer request for the same key with other lines replaced this
        // pass; keep its result instead of caching a stale one.
        if inFlight[key]?.fingerprint == fingerprint {
            inFlight[key] = nil
            store(diff, fingerprint: fingerprint, for: key)
        }
        return diff
    }

    public func removeAll() {
        entries.removeAll()
        recency.removeAll()
    }

    private func store(_ diff: HighlightedDiff, fingerprint: Int, for key: HighlightKey) {
        entries[key] = Entry(fingerprint: fingerprint, diff: diff)
        touch(key)
        while recency.count > capacity {
            let evicted = recency.removeFirst()
            entries[evicted] = nil
        }
    }

    private func touch(_ key: HighlightKey) {
        if let position = recency.lastIndex(of: key) {
            recency.remove(at: position)
        }
        recency.append(key)
    }

    private static func fingerprint(_ lines: [DiffSourceLine]) -> Int {
        var hasher = Hasher()
        hasher.combine(lines)
        return hasher.finalize()
    }
}
