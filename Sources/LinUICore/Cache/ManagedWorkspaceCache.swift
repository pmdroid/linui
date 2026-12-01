import Foundation

/// One open store file. The app's is a SwiftData container
/// (`SwiftDataWorkspaceCache` in LinUIFeatures); tests use fakes.
public protocol WorkspaceStoreConnection: Sendable {
    func load() async throws -> WorkspaceSnapshot?
    func apply(_ changes: WorkspaceCacheChanges) async throws
    func saveIssue(_ detail: IssueDetail) async throws
    /// Deletes every row, as a fallback in case the files can't be removed.
    func deleteAll() async throws
    /// Called once, before the files are deleted or another connection opens.
    /// Nothing is called on the connection afterwards.
    func close() async
}

/// Opens the store file at a URL.
public protocol WorkspaceStoreOpening: Sendable {
    func open(at url: URL) async throws -> any WorkspaceStoreConnection
}

public enum WorkspaceStoreError: Error, Equatable, LocalizedError {
    /// Another process, or another cache object in this one, has the store
    /// open. Nothing was read, written or deleted.
    case inUse(path: String)
    /// The store failed and was replaced by an empty one, dropping this write.
    case rebuilt(reason: String)

    public var isInUse: Bool {
        if case .inUse = self {
            return true
        }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case let .inUse(path):
            "The offline cache at \(path) is open in another LinUI process."
        case let .rebuilt(reason):
            "The offline cache failed and was reset: \(reason)"
        }
    }
}

/// The lifecycle of one store file, shared by the app's SwiftData cache and
/// the tests:
///
/// - Operations run one at a time. One can't start while another waits on
///   the store, so `wipe()` never deletes files under a running fetch.
/// - At most one connection is open, and it is closed before any store file
///   is deleted.
/// - A store that fails to open, fetch or save is closed, deleted and opened
///   again empty, with one log line. `load()` then returns nil; a failed write
///   throws `WorkspaceStoreError.rebuilt`, and `WorkspaceCacheSync` reloads
///   before the next write, so the next poll refills the cache.
/// - A `StoreFileLock` beside the store is held while it is open. When another
///   process holds it, every call throws `WorkspaceStoreError.inUse` and
///   touches no file; a later call takes the store over once it is free.
///
/// Each workspace gets its own directory, so a wipe only ever deletes the
/// store this object opened.
public actor ManagedWorkspaceCache: WorkspaceCache {
    public static let storeFileName = "workspace.store"

    public nonisolated let directory: URL
    private let opener: any WorkspaceStoreOpening
    private let log: @Sendable (String) -> Void
    private var connection: (any WorkspaceStoreConnection)?
    private var lock: StoreFileLock?
    /// "In use" is logged once per stretch, not on every poll.
    private var reportedInUse = false
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - directory: holds the store, its SQLite sidecars and the lock file.
    ///     `wipe()` deletes it, so give each store a directory of its own.
    ///   - log: receives one line per recovery or refused store.
    public init(
        directory: URL,
        opener: any WorkspaceStoreOpening,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.directory = directory
        self.opener = opener
        self.log = log
    }

    public nonisolated var storeURL: URL {
        directory.appendingPathComponent(Self.storeFileName, isDirectory: false)
    }

    /// The store and the files SQLite keeps beside it.
    public nonisolated var storeFiles: [URL] {
        ["", "-wal", "-shm", "-journal"].map {
            directory.appendingPathComponent(Self.storeFileName + $0, isDirectory: false)
        }
    }

    public nonisolated var lockURL: URL {
        directory.appendingPathComponent(Self.storeFileName + StoreFileLock.fileSuffix, isDirectory: false)
    }

    public var isOpen: Bool {
        connection != nil
    }

    public func load() async throws -> WorkspaceSnapshot? {
        await acquire()
        defer { release() }
        guard connection != nil || FileManager.default.fileExists(atPath: storeURL.path) else {
            return nil
        }
        return try await perform("read") { try await $0.load() } ?? nil
    }

    public func apply(_ changes: WorkspaceCacheChanges) async throws {
        await acquire()
        defer { release() }
        guard try await perform("save the inbox", { try await $0.apply(changes) }) != nil else {
            throw WorkspaceStoreError.rebuilt(reason: "the inbox wasn't saved")
        }
    }

    public func saveIssue(_ detail: IssueDetail) async throws {
        await acquire()
        defer { release() }
        guard try await perform("save an issue", { try await $0.saveIssue(detail) }) != nil else {
            throw WorkspaceStoreError.rebuilt(reason: "the issue wasn't saved")
        }
    }

    /// Closes the store, then deletes its directory. Refuses, and deletes
    /// nothing, while another process holds the store.
    public func wipe() async throws {
        await acquire()
        defer { release() }
        if let open = connection {
            // Delete the rows first, in case the files can't be removed.
            try? await open.deleteAll()
        }
        await closeConnection()
        guard FileManager.default.fileExists(atPath: directory.path) else {
            lock = nil
            return
        }
        try takeLock()
        try deleteStoreFiles()
        try FileManager.default.removeItem(at: directory)
        lock = nil
    }

    /// Closes the store and releases its lock, keeping the files. The next
    /// call opens it again.
    public func close() async {
        await acquire()
        defer { release() }
        await closeConnection()
        lock = nil
    }

    // MARK: Opening and recovery

    /// Runs `body` on the open store. When the store fails, it is rebuilt
    /// empty and the result is nil.
    private func perform<Value: Sendable>(
        _ operation: String,
        _ body: @Sendable (any WorkspaceStoreConnection) async throws -> Value
    ) async throws -> Value? {
        let store = try await openConnection()
        do {
            return try await body(store)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try await rebuild(because: "couldn't \(operation): \(Self.describe(error))")
            return nil
        }
    }

    private func openConnection() async throws -> any WorkspaceStoreConnection {
        if let connection {
            return connection
        }
        try takeLock()
        do {
            let opened = try await opener.open(at: storeURL)
            connection = opened
            return opened
        } catch {
            try await rebuild(because: "couldn't open: \(Self.describe(error))")
            guard let connection else {
                throw WorkspaceStoreError.rebuilt(reason: "the new store didn't open")
            }
            return connection
        }
    }

    /// Drops the connection, deletes the store files and opens an empty store.
    /// When that fails too, no connection stays open and the next call tries again.
    private func rebuild(because reason: String) async throws {
        log(
            "Workspace cache at \(storeURL.path) \(reason). Deleted it and started empty; the next poll refills it."
        )
        await closeConnection()
        try deleteStoreFiles()
        connection = try await opener.open(at: storeURL)
    }

    private func closeConnection() async {
        let open = connection
        connection = nil
        await open?.close()
    }

    private func takeLock() throws {
        guard lock == nil else {
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let taken = try StoreFileLock(url: lockURL) else {
            if !reportedInUse {
                reportedInUse = true
                log("Workspace cache at \(storeURL.path) is open in another LinUI process; not using it.")
            }
            throw WorkspaceStoreError.inUse(path: storeURL.path)
        }
        reportedInUse = false
        lock = taken
    }

    private func deleteStoreFiles() throws {
        precondition(connection == nil, "A store file is deleted only after its connection is closed")
        for file in storeFiles where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    // MARK: One operation at a time

    /// Actor methods interleave at every `await`. The store calls await,
    /// so this queue keeps a second operation from starting in between.
    private func acquire() async {
        guard isBusy else {
            isBusy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            isBusy = false
        } else {
            // The next waiter runs with the queue still marked busy.
            waiters.removeFirst().resume()
        }
    }

    private static func describe(_ error: any Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(describing: error)
    }
}
