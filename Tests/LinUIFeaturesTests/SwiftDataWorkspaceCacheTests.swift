import Foundation
import LinUICore
import LinUIFeatures
import Testing

/// Runs the real SwiftData store against a temporary directory. macOS only,
/// like the rest of LinUIFeatures.
struct SwiftDataWorkspaceCacheTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aNewProcessReadsTheLastInboxAndOpenedIssues() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstCache = SwiftDataWorkspaceCache(directory: directory)
        let firstRun = WorkspaceCacheSync(cache: firstCache, now: { [now] in now })
        #expect(await firstRun.restore() == nil)
        await firstRun.setViewer("u-1")
        await firstRun.record(items: [row("a", issueID: "issue-1"), row("b", minutesAgo: 3)])
        await firstRun.recordIssue(issue("issue-1"))
        #expect(await firstRun.lastError == nil)

        // A fresh store object on the same files stands in for a cold launch.
        // It can't open the store while the first one has it.
        await #expect(throws: WorkspaceStoreError.self) {
            try await SwiftDataWorkspaceCache(directory: directory).load()
        }
        await firstCache.close()
        let secondRun = WorkspaceCacheSync(cache: SwiftDataWorkspaceCache(directory: directory))
        let restored = try #require(await secondRun.restore())
        #expect(restored.ownerID == "u-1")
        #expect(restored.items.map(\.id) == ["a", "b"])
        #expect(restored.items.first == row("a", issueID: "issue-1"))
        #expect(restored.issues["issue-1"] == issue("issue-1"))
        #expect(restored.buckets.map(\.key) == ["all", "noProject"])
    }

    @Test func reconcileUpdatesAndRemovesRows() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = SwiftDataWorkspaceCache(directory: directory)
        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        _ = await sync.restore()
        await sync.record(
            items: [row("a", issueID: "issue-1"), row("b", issueID: "issue-2")]
        )
        await sync.recordIssue(issue("issue-1"))
        await sync.recordIssue(issue("issue-2"))

        var read = row("a", issueID: "issue-1")
        read.readAt = now
        var snoozed = row("c")
        snoozed.snoozedUntilAt = now.addingTimeInterval(3600)
        await sync.record(items: [read, snoozed, row("d", minutesAgo: 0)])
        #expect(await sync.lastError == nil)

        // Updating an opened issue replaces its comments.
        var edited = issue("issue-1")
        edited.comments.removeLast()
        edited.title = "Renamed"
        await sync.recordIssue(edited)

        let stored = try #require(try await cache.load())
        #expect(stored.items.map(\.id) == ["d", "a"])
        #expect(stored.items.last?.readAt == now)
        #expect(stored.issues.keys.sorted() == ["issue-1"])
        #expect(stored.issues["issue-1"] == edited)
    }

    @Test func wipeLeavesNoFilesBehind() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = SwiftDataWorkspaceCache(directory: directory)
        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        _ = await sync.restore()
        await sync.record(items: [row("a", issueID: "issue-1")])
        await sync.recordIssue(issue("issue-1"))
        #expect(FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))

        await sync.wipe()
        #expect(await sync.lastError == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))
        #expect(try await cache.load() == nil)
    }

    @Test func aCorruptStoreIsReplacedByAnEmptyOneThatTheNextPollRefills() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appending(path: ManagedWorkspaceCache.storeFileName)
        try Data(repeating: 0xA5, count: 8192).write(to: storeFile)

        let cache = SwiftDataWorkspaceCache(directory: directory)
        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        #expect(await sync.restore() == nil)
        #expect(await cache.isOpen)
        await sync.record(items: [row("a")])
        #expect(await sync.lastError == nil)
        #expect(try await cache.load()?.items.map(\.id) == ["a"])

        await cache.close()
        let reopened = SwiftDataWorkspaceCache(directory: directory)
        #expect(try await reopened.load()?.items.map(\.id) == ["a"])
    }

    @Test func aWipedCacheClosesItsStoreAndCanBeUsedAgain() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = SwiftDataWorkspaceCache(directory: directory)
        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        _ = await sync.restore()
        await sync.record(items: [row("a")])
        #expect(await cache.isOpen)

        await sync.wipe()
        #expect(await !(cache.isOpen))
        #expect(!FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))

        // Signing in again in the same process opens a new store.
        #expect(await sync.restore() == nil)
        await sync.record(items: [row("b")])
        #expect(await sync.lastError == nil)
        #expect(try await cache.load()?.items.map(\.id) == ["b"])

        // Nothing of the first container is left holding the file.
        await cache.close()
        let other = SwiftDataWorkspaceCache(directory: directory)
        #expect(try await other.load()?.items.map(\.id) == ["b"])
    }

    /// Each workspace gets its own store, so one workspace's rows never
    /// show in another's inbox, and removing one leaves the others. A store
    /// is locked while open, so each one is written and closed first.
    @Test func eachWorkspaceHasItsOwnStore() async throws {
        let account = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: account) }
        let caches = SwiftDataWorkspaceCaches(accountDirectory: account)
        let root = account.appending(path: "WorkspaceCaches")
        // Left by a build from before multi-workspace sign-in.
        let legacy = account.appending(path: "WorkspaceCache")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        for (workspaceID, rowID) in [("org-1", "w1-a"), ("org-2", "w2-a")] {
            let cache = SwiftDataWorkspaceCache(directory: root.appending(path: workspaceID))
            let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
            _ = await sync.restore()
            await sync.record(items: [row(rowID)])
            await cache.close()
        }

        #expect(await caches.cache(for: "org-1").restore()?.items.map(\.id) == ["w1-a"])
        #expect(await caches.cache(for: "org-2").restore()?.items.map(\.id) == ["w2-a"])

        caches.removeCaches(keeping: ["org-2"])
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }
        #expect(!exists(root.appending(path: "org-1")))
        #expect(exists(root.appending(path: "org-2")))
        #expect(!exists(legacy))
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "LinUIWorkspaceCacheTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func row(_ id: String, issueID: String? = nil, minutesAgo: Double = 1) -> InboxItem {
        InboxItem(
            id: id,
            type: "issueComment",
            category: .issue,
            createdAt: now.addingTimeInterval(-minutesAgo * 60),
            actor: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil),
            title: "Row \(id)",
            message: NotificationMessage(comment: MessageBody(body: "Body \(id)")),
            issueID: issueID
        )
    }

    private func issue(_ id: String) -> IssueDetail {
        let author = Person(id: "maya", displayName: "Maya Chen", avatarURL: nil)
        return IssueDetail(
            id: id,
            identifier: "ARC-1",
            title: "Issue \(id)",
            url: URL(string: "https://linear.app/northwind/issue/\(id)")!,
            descriptionText: "Steps",
            priorityLabel: nil,
            dueDate: nil,
            stateName: "Todo",
            stateType: "unstarted",
            stateColor: "#e2e2e2",
            assignee: nil,
            labels: [IssueLabel(name: "Bug", color: "#eb5757")],
            projectName: nil,
            teamKey: "ARC",
            comments: [
                IssueComment(
                    id: "\(id)-c1",
                    body: "First",
                    createdAt: now.addingTimeInterval(-600),
                    url: nil,
                    parentID: nil,
                    author: author
                ),
                IssueComment(
                    id: "\(id)-c2",
                    body: "Reply",
                    createdAt: now.addingTimeInterval(-300),
                    url: nil,
                    parentID: "\(id)-c1",
                    author: author
                ),
            ]
        )
    }
}
