import Foundation
import LinUICore
import Testing

/// The store lifecycle around the SwiftData cache, against a fake store that
/// counts open connections and fails on command. LinUIFeaturesTests runs the
/// real SwiftData store on macOS.
struct ManagedWorkspaceCacheTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aStoreThatFailsAWriteIsRebuiltAndTheNextPollRefillsIt() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = FakeStoreDisk()
        let logs = LogLines()
        let cache = ManagedWorkspaceCache(directory: directory, opener: disk, log: { logs.append($0) })
        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        _ = await sync.restore()
        await sync.setViewer("u-1")
        await sync.record(items: [cacheItem("a"), cacheItem("b")])

        // SQLite error 14 on the open container, as in the bug report.
        await disk.breakOpenConnections()
        #expect(await sync.record(items: [cacheItem("a"), cacheItem("b"), cacheItem("c")]) == nil)
        #expect(await sync.lastError?.contains("reset") == true)
        #expect(logs.lines.count == 1)

        // The next poll writes to a new, empty store, all rows at once.
        let refill = await sync.record(items: [cacheItem("a"), cacheItem("b"), cacheItem("c")])
        #expect(refill?.upsertedItems.map(\.id) == ["a", "b", "c"])
        #expect(await sync.lastError == nil)
        #expect(try await cache.load()?.items.map(\.id) == ["a", "b", "c"])

        #expect(await disk.deadCalls == 1)
        #expect(await disk.opened == 2)
        #expect(await disk.maxOpen == 1)
    }

    @Test func aFailingReadStartsEmptyInsteadOfFailingAgain() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = FakeStoreDisk()
        let cache = ManagedWorkspaceCache(directory: directory, opener: disk)
        try await cache.apply(WorkspaceCacheChanges(upsertedItems: [cacheItem("a")], syncedAt: now))

        await disk.breakOpenConnections()
        #expect(try await cache.load() == nil)
        #expect(try await cache.load() == nil)
        try await cache.saveIssue(cachedIssue("issue-1"))
        #expect(try await cache.load()?.issues.keys.sorted() == ["issue-1"])
        #expect(await disk.deadCalls == 1)
        #expect(await disk.maxOpen == 1)
    }

    @Test func aStoreFileThatWontOpenIsDeletedAndReplaced() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = FakeStoreDisk()
        let logs = LogLines()
        let cache = ManagedWorkspaceCache(directory: directory, opener: disk, log: { logs.append($0) })
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FakeStoreDisk.corruptBytes.write(to: cache.storeURL)
        try Data("stale".utf8).write(to: directory.appendingPathComponent("workspace.store-wal"))

        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        #expect(await sync.restore() == nil)
        #expect(await sync.lastError == nil)
        #expect(logs.lines.count == 1)
        #expect(!FileManager.default
            .fileExists(atPath: directory.appendingPathComponent("workspace.store-wal").path))

        await sync.record(items: [cacheItem("a")])
        #expect(try await cache.load()?.items.map(\.id) == ["a"])
    }

    @Test func wipeClosesTheStoreFirstAndTheCacheCanBeUsedAgain() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = FakeStoreDisk()
        let cache = ManagedWorkspaceCache(directory: directory, opener: disk)
        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        _ = await sync.restore()
        await sync.record(items: [cacheItem("a")])
        #expect(await cache.isOpen)

        await sync.wipe()
        #expect(await sync.lastError == nil)
        #expect(await disk.openCount == 0)
        #expect(await !(cache.isOpen))
        #expect(!FileManager.default.fileExists(atPath: directory.path))

        // Sign in again in the same process.
        #expect(await sync.restore() == nil)
        await sync.record(items: [cacheItem("b")])
        #expect(try await cache.load()?.items.map(\.id) == ["b"])
        #expect(await disk.maxOpen == 1)
        #expect(await disk.usedAfterClose == 0)
    }

    @Test func wipeWaitsForARunningRead() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = FakeStoreDisk(slowReads: true)
        let cache = ManagedWorkspaceCache(directory: directory, opener: disk)
        try await cache.apply(WorkspaceCacheChanges(upsertedItems: [cacheItem("a")], syncedAt: now))

        let read = Task { try await cache.load() }
        while await disk.readsStarted == 0 {
            await Task.yield()
        }
        try await cache.wipe()
        // The wipe waited for the read, which still saw its file.
        #expect(try await read.value?.items.map(\.id) == ["a"])
        #expect(await disk.readsThatLostTheirFile == 0)
        #expect(await disk.openCount == 0)
        #expect(await disk.usedAfterClose == 0)
    }

    @Test func aSecondCacheOnTheSameStoreIsRefusedUntilTheFirstCloses() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = FakeStoreDisk()
        let logs = LogLines()
        let first = ManagedWorkspaceCache(directory: directory, opener: disk)
        try await first.apply(WorkspaceCacheChanges(upsertedItems: [cacheItem("a")], syncedAt: now))

        // A second process (or cache object) on the same file.
        let second = ManagedWorkspaceCache(directory: directory, opener: disk, log: { logs.append($0) })
        await #expect(throws: WorkspaceStoreError.inUse(path: second.storeURL.path)) {
            try await second.load()
        }
        await #expect(throws: WorkspaceStoreError.inUse(path: second.storeURL.path)) {
            try await second.wipe()
        }
        // Restoring there neither reads nor resets the other process's store.
        let sync = WorkspaceCacheSync(cache: second)
        #expect(await sync.restore() == nil)
        #expect(FileManager.default.fileExists(atPath: first.storeURL.path))
        #expect(logs.lines.count == 1)

        await first.close()
        #expect(try await second.load()?.items.map(\.id) == ["a"])
        #expect(await disk.maxOpen == 1)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("linui-store-\(UUID().uuidString)", isDirectory: true)
    }
}

/// Stands in for SQLite files: rows live in memory per path and vanish when
/// the file is deleted. Counts open connections and calls on broken ones.
actor FakeStoreDisk: WorkspaceStoreOpening {
    static let corruptBytes = Data("not a database".utf8)

    private let slowReads: Bool
    private var openIDs: Set<Int> = []
    private var broken: Set<Int> = []
    private var rows: [String: WorkspaceSnapshot] = [:]
    private(set) var opened = 0
    private(set) var maxOpen = 0
    /// Calls on a connection after its store failed.
    private(set) var deadCalls = 0
    private(set) var usedAfterClose = 0
    private(set) var readsStarted = 0
    private(set) var readsThatLostTheirFile = 0

    init(slowReads: Bool = false) {
        self.slowReads = slowReads
    }

    var openCount: Int {
        openIDs.count
    }

    func open(at url: URL) throws -> any WorkspaceStoreConnection {
        let path = url.path
        if FileManager.default.contents(atPath: path) == Self.corruptBytes {
            throw ScriptedFailure(message: "file is not a database (26)")
        }
        if !FileManager.default.fileExists(atPath: path) {
            _ = FileManager.default.createFile(atPath: path, contents: Data())
            rows[path] = nil
        }
        opened += 1
        openIDs.insert(opened)
        maxOpen = max(maxOpen, openIDs.count)
        return FakeStoreConnection(disk: self, id: opened, path: path)
    }

    func breakOpenConnections() {
        broken.formUnion(openIDs)
    }

    func load(_ id: Int, path: String) async throws -> WorkspaceSnapshot? {
        try check(id)
        readsStarted += 1
        if slowReads {
            for _ in 0 ..< 20 {
                await Task.yield()
            }
            if !FileManager.default.fileExists(atPath: path) {
                readsThatLostTheirFile += 1
            }
        }
        return rows[path]
    }

    func apply(_ id: Int, path: String, changes: WorkspaceCacheChanges) throws {
        try check(id)
        rows[path] = changes.applied(to: rows[path])
    }

    func saveIssue(_ id: Int, path: String, detail: IssueDetail) throws {
        try check(id)
        var next = rows[path] ?? WorkspaceSnapshot()
        next.issues[detail.id] = detail
        rows[path] = next
    }

    func deleteAll(_ id: Int, path: String) throws {
        try check(id)
        rows[path] = nil
    }

    func close(_ id: Int) {
        openIDs.remove(id)
    }

    private func check(_ id: Int) throws {
        guard openIDs.contains(id) else {
            usedAfterClose += 1
            throw ScriptedFailure(message: "closed")
        }
        if broken.contains(id) {
            deadCalls += 1
            throw ScriptedFailure(message: "unable to open database file (14)")
        }
    }
}

struct FakeStoreConnection: WorkspaceStoreConnection {
    let disk: FakeStoreDisk
    let id: Int
    let path: String

    func load() async throws -> WorkspaceSnapshot? {
        try await disk.load(id, path: path)
    }

    func apply(_ changes: WorkspaceCacheChanges) async throws {
        try await disk.apply(id, path: path, changes: changes)
    }

    func saveIssue(_ detail: IssueDetail) async throws {
        try await disk.saveIssue(id, path: path, detail: detail)
    }

    func deleteAll() async throws {
        try await disk.deleteAll(id, path: path)
    }

    func close() async {
        await disk.close(id)
    }
}

/// Collects the cache's log lines.
final class LogLines: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func append(_ line: String) {
        lock.lock()
        stored.append(line)
        lock.unlock()
    }
}
