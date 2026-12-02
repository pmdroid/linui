import Foundation
import Observation

public struct ViewedFilesStore {
    public static let keyPrefix = "review.viewed."
    private static let lifetime: TimeInterval = 60 * 24 * 60 * 60

    private struct Entry: Codable {
        var head: String?
        var files: Set<String>
        var updatedAt: Date
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func viewed(in ref: PullRequestRef, now: Date = .now) -> Set<String> {
        guard let entry = entry(for: key(for: ref)),
              now.timeIntervalSince(entry.updatedAt) < Self.lifetime
        else {
            return []
        }
        return entry.files
    }

    public func save(_ viewed: Set<String>, in ref: PullRequestRef, head: String? = nil, now: Date = .now) {
        if viewed.isEmpty {
            defaults.removeObject(forKey: key(for: ref))
        } else if let data = try? JSONEncoder().encode(Entry(head: head, files: viewed, updatedAt: now)) {
            defaults.set(data, forKey: key(for: ref))
        }
    }

    public func prune(now: Date = .now) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.keyPrefix) {
            guard let entry = entry(for: key), now.timeIntervalSince(entry.updatedAt) < Self.lifetime else {
                defaults.removeObject(forKey: key)
                continue
            }
        }
    }

    private func entry(for key: String) -> Entry? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Entry.self, from: $0) }
    }

    private func key(for ref: PullRequestRef) -> String {
        Self.keyPrefix + ref.key.id
    }
}

/// State for one pull request window: loading, the parsed diff or the
/// error, and the local "viewed" marks.
@MainActor
@Observable
public final class PullRequestReviewModel {
    public typealias Loader = @Sendable (PullRequestRef) async throws -> PullRequestSnapshot

    public enum Phase: Equatable, Sendable {
        case loading
        case loaded(PullRequestDiff)
        case failed(PullRequestLoadError)
    }

    public let ref: PullRequestRef
    public private(set) var phase: Phase = .loading
    public private(set) var viewed: Set<String>
    public private(set) var loadStarted = ContinuousClock.now
    public private(set) var hasNewCommits = false
    @ObservationIgnored private var loadGeneration = 0

    @ObservationIgnored private let loader: Loader
    @ObservationIgnored private let store: ViewedFilesStore

    public init(ref: PullRequestRef, store: ViewedFilesStore = ViewedFilesStore(), loader: @escaping Loader) {
        self.ref = ref
        self.store = store
        self.loader = loader
        viewed = store.viewed(in: ref)
    }

    public convenience init(
        ref: PullRequestRef,
        client: PullRequestDiffClient,
        store: ViewedFilesStore = ViewedFilesStore()
    ) {
        self.init(ref: ref, store: store) { ref in
            try await client.load(ref)
        }
    }

    public var diff: PullRequestDiff? {
        if case let .loaded(diff) = phase {
            return diff
        }
        return nil
    }

    /// Loads, or reloads, the pull request. A reload keeps the current diff
    /// on screen until the new one is ready.
    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        loadStarted = .now
        if diff == nil {
            phase = .loading
        }
        do {
            let snapshot = try await loader(ref)
            // Parsing a few thousand patches is quick, but not quick enough
            // for the main thread.
            let diff = await Task.detached(priority: .userInitiated) {
                PullRequestDiff(snapshot)
            }.value
            guard generation == loadGeneration, !Task.isCancelled else { return }
            if diff.metadata.state == .closed || diff.metadata.state == .merged {
                viewed = []
                store.save([], in: ref)
            } else {
                viewed = store.viewed(in: ref).intersection(diff.files.map(\.viewedKey))
            }
            hasNewCommits = false
            phase = .loaded(diff)
        } catch {
            // A closed window cancels its load; there is nothing to show.
            guard generation == loadGeneration, !Task.isCancelled, !(error is CancellationError) else {
                return
            }
            phase = .failed(Self.loadError(error))
        }
    }

    private static func loadError(_ error: any Error) -> PullRequestLoadError {
        if let error = error as? PullRequestLoadError {
            return error
        }
        if let error = error as? GitHubTokenStoreError, error == .notConnected {
            return .notConnected
        }
        return .network(error.localizedDescription)
    }

    public func isViewed(_ file: PullRequestFileDiff) -> Bool {
        viewed.contains(file.viewedKey)
    }

    public func setViewed(_ isViewed: Bool, for file: PullRequestFileDiff) {
        if isViewed {
            viewed.insert(file.viewedKey)
        } else {
            viewed.remove(file.viewedKey)
        }
        // Marks for older versions of a file are dropped on save.
        let current = Set(diff?.files.map(\.viewedKey) ?? [])
        if let diff, diff.metadata.state == .open || diff.metadata.state == .draft {
            store.save(viewed.intersection(current), in: ref, head: diff.metadata.headSHA)
        }
    }

    public func checkHead(using client: any PullRequestReviewSubmitting) async {
        guard let current = diff?.metadata.headSHA, let latest = try? await client.headSHA(of: ref),
              !Task.isCancelled, current == diff?.metadata.headSHA
        else { return }
        hasNewCommits = current.caseInsensitiveCompare(latest) != .orderedSame
    }

    public var viewedCount: Int {
        diff?.files.count { viewed.contains($0.viewedKey) } ?? 0
    }
}
