import Foundation
import LinUICore
import Testing

struct WorkspaceCacheSyncTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func coldLaunchRestoresTheLastInboxAndOpenedIssues() async {
        // First run: online, the user polls and opens an issue.
        let disk = InMemoryWorkspaceCache()
        let online = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        #expect(await online.restore() == nil)
        await online.setViewer("u-1")
        await online.record(items: [cacheItem("a", issueID: "issue-1"), cacheItem("b")])
        await online.recordIssue(cachedIssue("issue-1"))

        // Second run, network off: only the disk is read.
        let offline = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        let restored = await offline.restore()
        #expect(restored?.ownerID == "u-1")
        #expect(restored?.items.map(\.id) == ["a", "b"])
        #expect(restored?.issues["issue-1"] == cachedIssue("issue-1"))
        #expect(restored?.buckets.first?.itemIDs == ["a", "b"])
    }

    @Test func eachPollReconcilesIntoTheCache() async {
        let disk = InMemoryWorkspaceCache()
        let sync = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        _ = await sync.restore()
        await sync.record(items: [cacheItem("a"), cacheItem("b")])

        var read = cacheItem("a")
        read.readAt = now
        let changes = await sync.record(items: [read, cacheItem("c")])

        #expect(Set(changes?.upsertedItems.map(\.id) ?? []) == ["a", "c"])
        #expect(changes?.removedItemIDs == ["b"])
        let stored = await disk.snapshot
        #expect(stored?.items.map(\.id).sorted() == ["a", "c"])
        #expect(stored?.items.first { $0.id == "a" }?.readAt == now)
    }

    @Test func storedItemsReadsTheDiskForDebugExports() async {
        let disk = InMemoryWorkspaceCache()
        let sync = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        #expect(await sync.storedItems() == nil)
        _ = await sync.restore()
        #expect(await sync.storedItems() == [])
        await sync.record(items: [cacheItem("a")])
        #expect(await sync.storedItems()?.map(\.id) == ["a"])
        await sync.wipe()
        #expect(await sync.storedItems() == nil)
    }

    @Test func signOutWipesEverythingAndDropsLateWrites() async {
        let disk = InMemoryWorkspaceCache()
        let sync = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        _ = await sync.restore()
        await sync.setViewer("u-1")
        await sync.record(items: [cacheItem("a", issueID: "issue-1")])
        await sync.recordIssue(cachedIssue("issue-1"))

        await sync.wipe()
        #expect(await disk.snapshot == nil)

        // A poll or issue load that finishes after sign-out writes nothing.
        #expect(await sync.record(items: [cacheItem("late")]) == nil)
        await sync.recordIssue(cachedIssue("issue-2"))
        #expect(await disk.snapshot == nil)

        // Signing in again starts from an empty cache, owned by the new user.
        #expect(await sync.restore() == nil)
        await sync.record(items: [cacheItem("fresh")])
        #expect(await disk.snapshot?.ownerID == nil)
        await sync.setViewer("u-2")
        await sync.record(items: [cacheItem("fresh")])
        #expect(await disk.snapshot?.items.map(\.id) == ["fresh"])
        #expect(await disk.snapshot?.ownerID == "u-2")
    }

    /// The same person is a different user in each workspace, and a user id
    /// alone doesn't name the workspace: the owner records both.
    @Test func theOwnerIncludesTheWorkspace() async {
        let disk = InMemoryWorkspaceCache(snapshot: WorkspaceSnapshot(
            ownerID: "u-1",
            items: [cacheItem("legacy")]
        ))
        let sync = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        _ = await sync.restore()

        // A cache owned by the bare user id (before workspaces) is reset.
        await sync.setOwner(workspaceID: "org-1", userID: "u-1")
        #expect(await disk.snapshot?.ownerID == "org-1/u-1")
        #expect(await disk.snapshot?.items.isEmpty == true)

        await sync.record(items: [cacheItem("mine")])
        await sync.setOwner(workspaceID: "org-1", userID: "u-1")
        #expect(await disk.snapshot?.items.map(\.id) == ["mine"])

        // Same user id, other workspace: not this cache's rows.
        await sync.setOwner(workspaceID: "org-2", userID: "u-1")
        #expect(await disk.snapshot?.ownerID == "org-2/u-1")
        #expect(await disk.snapshot?.items.isEmpty == true)
    }

    @Test func writesWaitForRestore() async {
        let disk = InMemoryWorkspaceCache()
        let sync = WorkspaceCacheSync(cache: disk)
        #expect(await sync.record(items: [cacheItem("a")]) == nil)
        await sync.setViewer("u-1")
        #expect(await disk.snapshot == nil)
    }

    @Test func anotherAccountsCacheIsResetWhenTheViewerLoads() async {
        let disk = InMemoryWorkspaceCache(snapshot: WorkspaceSnapshot(
            ownerID: "u-1",
            items: [cacheItem("theirs", issueID: "issue-1")],
            issues: ["issue-1": cachedIssue("issue-1")]
        ))
        let sync = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        _ = await sync.restore()
        await sync.setViewer("u-2")

        var stored = await disk.snapshot
        #expect(stored?.ownerID == "u-2")
        #expect(stored?.items.isEmpty == true)
        #expect(stored?.issues.isEmpty == true)

        await sync.record(items: [cacheItem("mine")])
        stored = await disk.snapshot
        #expect(stored?.items.map(\.id) == ["mine"])
    }

    @Test func aPollBeforeTheViewerLoadsIsStillResetForAnotherAccount() async {
        let disk = InMemoryWorkspaceCache(snapshot: WorkspaceSnapshot(
            ownerID: "u-1",
            items: [cacheItem("shared", issueID: "issue-1")],
            issues: ["issue-1": cachedIssue("issue-1")]
        ))
        let sync = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        _ = await sync.restore()
        // The first poll lands before the account request returns.
        await sync.record(items: [cacheItem("shared", issueID: "issue-1")])
        #expect(await disk.snapshot?.issues.keys.sorted() == ["issue-1"])

        await sync.setViewer("u-2")
        #expect(await disk.snapshot?.issues.isEmpty == true)
        #expect(await disk.snapshot?.ownerID == "u-2")
    }

    @Test func theSameViewerKeepsTheCache() async {
        let disk = InMemoryWorkspaceCache(snapshot: WorkspaceSnapshot(
            ownerID: "u-1",
            items: [cacheItem("a")]
        ))
        let sync = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        _ = await sync.restore()
        await sync.setViewer("u-1")
        #expect(await disk.snapshot?.items.map(\.id) == ["a"])
    }

    @Test func aFailedWriteIsReportedAndTheNextOneReloads() async {
        let disk = InMemoryWorkspaceCache()
        let sync = WorkspaceCacheSync(cache: disk, now: { [now] in now })
        _ = await sync.restore()
        await disk.setFailure(ScriptedFailure(message: "disk full"))
        #expect(await sync.record(items: [cacheItem("a")]) == nil)
        #expect(await sync.lastError == "disk full")

        await disk.setFailure(nil)
        let changes = await sync.record(items: [cacheItem("a")])
        #expect(changes?.upsertedItems.map(\.id) == ["a"])
        #expect(await sync.lastError == nil)
    }

    @Test func anUnreadableCacheIsWipedAndTreatedAsEmpty() async {
        let disk = InMemoryWorkspaceCache(snapshot: WorkspaceSnapshot(items: [cacheItem("a")]))
        await disk.setFailure(ScriptedFailure(message: "corrupt"))
        let sync = WorkspaceCacheSync(cache: disk)
        #expect(await sync.restore() == nil)
        #expect(await sync.lastError == "corrupt")
    }
}

struct IssueDetailPersistenceTests {
    @Test func fetchedIssuesAreWrittenToTheCache() async throws {
        let disk = InMemoryWorkspaceCache()
        let sync = WorkspaceCacheSync(cache: disk)
        _ = await sync.restore()
        let store = IssueDetailStore(fetcher: FixedIssueFetcher(), persistence: sync)

        let fetched = try await store.refresh(id: "issue-1")
        #expect(await disk.snapshot?.issues["issue-1"] == fetched)
    }

    @Test func restoredIssuesShowWhenTheNetworkIsDown() async {
        let store = IssueDetailStore(fetcher: FailingIssueFetcher(), restored: [cachedIssue("issue-1")])
        #expect(store.cachedDetail(id: "issue-1") == cachedIssue("issue-1"))

        var last: IssueDetailSnapshot?
        for await snapshot in store.snapshots(for: "issue-1") {
            last = snapshot
        }
        #expect(last?.detail == cachedIssue("issue-1"))
        #expect(last?.errorMessage != nil)
    }
}

private struct FixedIssueFetcher: IssueDetailFetching {
    func fetchIssue(id: String) async throws -> IssueDetail {
        cachedIssue(id)
    }
}

private struct FailingIssueFetcher: IssueDetailFetching {
    func fetchIssue(id _: String) async throws -> IssueDetail {
        throw ScriptedFailure(message: "offline")
    }
}
