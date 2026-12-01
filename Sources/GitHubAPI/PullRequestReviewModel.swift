import Foundation
import Observation

/// Remembers which files of a pull request the user marked as viewed.
///
/// The marks are local to this Mac; GitHub's own "Viewed" state has no REST
/// API. A mark is keyed by path and blob SHA, so a file that changes after
/// it was marked shows as not viewed again, as on GitHub. Keys start with
/// `account.`, so signing out deletes them with the other account data.
public struct ViewedFilesStore {
    public static let keyPrefix = "account.github.viewedFiles."

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func viewed(in ref: PullRequestRef) -> Set<String> {
        Set(defaults.stringArray(forKey: key(for: ref)) ?? [])
    }

    public func save(_ viewed: Set<String>, in ref: PullRequestRef) {
        if viewed.isEmpty {
            defaults.removeObject(forKey: key(for: ref))
        } else {
            defaults.set(viewed.sorted(), forKey: key(for: ref))
        }
    }

    private func key(for ref: PullRequestRef) -> String {
        "\(Self.keyPrefix)\(ref.owner)/\(ref.repo)#\(ref.number)"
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
            phase = .loaded(diff)
        } catch {
            // A closed window cancels its load; there is nothing to show.
            guard !Task.isCancelled, !(error is CancellationError) else {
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
        store.save(viewed.intersection(current), in: ref)
    }

    public var viewedCount: Int {
        diff?.files.count { viewed.contains($0.viewedKey) } ?? 0
    }
}
