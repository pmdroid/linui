import Foundation
import LinUICore
import Testing

struct WorkspaceReconcilerTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func firstSyncInsertsEveryRowAndBuildsTheBuckets() {
        let fetched = [
            cacheItem("a", project: ("p-atlas", "Atlas"), minutesAgo: 5),
            cacheItem("b", project: nil, minutesAgo: 1),
        ]
        let changes = WorkspaceReconciler.reconcile(cached: nil, fetched: fetched, viewerID: "u-1", now: now)

        #expect(changes.resetsCache == false)
        #expect(changes.ownerID == "u-1")
        #expect(changes.upsertedItems.map(\.id) == ["b", "a"])
        #expect(changes.removedItemIDs.isEmpty)
        #expect(changes.removedIssueIDs.isEmpty)
        #expect(changes.syncedAt == now)
        #expect(changes.buckets.map(\.key) == ["all", "project:p-atlas", "noProject"])
        #expect(changes.buckets.map(\.position) == [0, 1, 2])
        #expect(changes.buckets.first?.itemIDs == ["b", "a"])
        #expect(changes.buckets.first?.unreadCount == 2)
    }

    @Test func newUpdatedAndRemovedRowsAreSeparated() {
        let cached = WorkspaceSnapshot(
            ownerID: "u-1",
            items: [cacheItem("same"), cacheItem("read-later"), cacheItem("archived")]
        )
        var nowRead = cacheItem("read-later")
        nowRead.readAt = now
        let fetched = [cacheItem("same"), nowRead, cacheItem("new", minutesAgo: 0)]

        let changes = WorkspaceReconciler.reconcile(
            cached: cached,
            fetched: fetched,
            viewerID: "u-1",
            now: now
        )

        #expect(Set(changes.upsertedItems.map(\.id)) == ["new", "read-later"])
        #expect(changes.upsertedItems.first { $0.id == "read-later" }?.readAt == now)
        #expect(changes.removedItemIDs == ["archived"])
        #expect(changes.buckets.first?.unreadCount == 2)

        let next = changes.applied(to: cached)
        #expect(next.items.map(\.id) == ["new", "read-later", "same"])
        #expect(next.items.first { $0.id == "read-later" }?.isUnread == false)
    }

    @Test func unchangedPollWritesNoRows() {
        let rows = [cacheItem("a"), cacheItem("b", minutesAgo: 2)]
        let cached = WorkspaceSnapshot(ownerID: "u-1", items: rows)
        let changes = WorkspaceReconciler.reconcile(cached: cached, fetched: rows, viewerID: "u-1", now: now)
        #expect(changes.upsertedItems.isEmpty)
        #expect(changes.removedItemIDs.isEmpty)
    }

    @Test func snoozedRowsLeaveTheCacheUntilTheyWake() {
        let cached = WorkspaceSnapshot(ownerID: "u-1", items: [cacheItem("a"), cacheItem("b")])
        var snoozed = cacheItem("b")
        snoozed.snoozedUntilAt = now.addingTimeInterval(3600)
        var woke = cacheItem("c")
        woke.snoozedUntilAt = now.addingTimeInterval(-60)

        let changes = WorkspaceReconciler.reconcile(
            cached: cached,
            fetched: [cacheItem("a"), snoozed, woke],
            viewerID: "u-1",
            now: now
        )
        #expect(changes.removedItemIDs == ["b"])
        #expect(changes.upsertedItems.map(\.id) == ["c"])
        #expect(changes.buckets.first?.itemIDs.contains("b") == false)
    }

    @Test func openedIssuesStayWhileARowPointsAtThem() {
        let cached = WorkspaceSnapshot(
            ownerID: "u-1",
            items: [cacheItem("a", issueID: "issue-1"), cacheItem("b", issueID: "issue-2")],
            issues: ["issue-1": cachedIssue("issue-1"), "issue-2": cachedIssue("issue-2")]
        )
        let changes = WorkspaceReconciler.reconcile(
            cached: cached,
            fetched: [cacheItem("a", issueID: "issue-1")],
            viewerID: "u-1",
            now: now
        )
        #expect(changes.removedItemIDs == ["b"])
        #expect(changes.removedIssueIDs == ["issue-2"])
        #expect(changes.applied(to: cached).issues.keys.sorted() == ["issue-1"])
    }

    @Test func anotherUsersPollResetsTheCache() {
        let cached = WorkspaceSnapshot(
            ownerID: "u-1",
            items: [cacheItem("theirs", issueID: "issue-1")],
            issues: ["issue-1": cachedIssue("issue-1")]
        )
        let changes = WorkspaceReconciler.reconcile(
            cached: cached,
            fetched: [cacheItem("mine")],
            viewerID: "u-2",
            now: now
        )
        #expect(changes.resetsCache)
        #expect(changes.ownerID == "u-2")
        #expect(changes.upsertedItems.map(\.id) == ["mine"])
        // Nothing to remove row by row: the reset already drops them.
        #expect(changes.removedItemIDs.isEmpty)
        #expect(changes.removedIssueIDs.isEmpty)

        let next = changes.applied(to: cached)
        #expect(next.ownerID == "u-2")
        #expect(next.items.map(\.id) == ["mine"])
        #expect(next.issues.isEmpty)
    }

    @Test func aPollWithoutAViewerKeepsTheCachedOwner() {
        let cached = WorkspaceSnapshot(ownerID: "u-1", items: [cacheItem("a")])
        let changes = WorkspaceReconciler.reconcile(cached: cached, fetched: [], viewerID: nil, now: now)
        #expect(changes.resetsCache == false)
        #expect(changes.ownerID == "u-1")
        #expect(changes.removedItemIDs == ["a"])
        #expect(changes.buckets.map(\.key) == ["all"])
    }

    @Test func duplicateRowsInAPollAreStoredOnce() {
        let changes = WorkspaceReconciler.reconcile(
            cached: nil,
            fetched: [cacheItem("a"), cacheItem("a")],
            viewerID: nil,
            now: now
        )
        #expect(changes.upsertedItems.map(\.id) == ["a"])
    }
}

struct CacheRecordTests {
    @Test func inboxRowsRoundTripThroughJSON() throws {
        var item = cacheItem("a", project: ("p-atlas", "Atlas"), issueID: "issue-1")
        item.snoozedUntilAt = Date(timeIntervalSince1970: 1_800_003_600)
        item.commentID = "c-2"
        item.commentParentID = "c-1"
        item.pullRequestID = "pr-1"
        item.notificationCategory = "mentions"
        item.url = URL(string: "https://linear.app/northwind/issue/ARC-1#comment-c-2")
        item.actor = Person(id: "u", displayName: "U", avatarURL: URL(string: "https://example.com/a.png"))
        item.message = NotificationMessage(
            comment: MessageBody(
                author: item.actor,
                body: "Ship it?",
                createdAt: Date(timeIntervalSince1970: 1)
            ),
            reactionEmoji: "👍"
        )

        let data = try WorkspaceCacheFormat.encode(item)
        #expect(try WorkspaceCacheFormat.decode(InboxItem.self, from: data) == item)
    }

    @Test func issuesRoundTripAsASnapshotPlusCommentRows() throws {
        var issue = cachedIssue("issue-1")
        issue.cycle = IssueCycle(id: "cy", number: 4, name: nil, startsAt: nil, endsAt: nil)
        issue.relations = [IssueRelation(
            id: "rel",
            type: "blocks",
            direction: .inverse,
            issue: RelatedIssue(
                id: "issue-9",
                identifier: "ARC-9",
                title: "Other",
                url: nil,
                stateName: "Todo",
                stateType: "unstarted",
                stateColor: "#e2e2e2"
            )
        )]
        issue.attachments = try [IssueAttachment(
            id: "att",
            title: "PR",
            subtitle: nil,
            url: #require(URL(string: "https://github.com/o/r/pull/1")),
            sourceType: "github",
            metadata: IssueAttachment.Metadata(number: 1, status: "open")
        )]

        let snapshot = try WorkspaceCacheFormat.decode(
            IssueDetail.self,
            from: WorkspaceCacheFormat.encode(issue.snapshotWithoutComments)
        )
        #expect(snapshot.comments.isEmpty)
        let comments = try issue.comments.map { comment in
            try WorkspaceCacheFormat.decode(IssueComment.self, from: WorkspaceCacheFormat.encode(comment))
        }
        #expect(snapshot.attaching(comments) == issue)
    }

    @Test func bucketKeysRoundTrip() {
        let ids: [InboxBucketID] = [.all, .project("p:1"), .noProject, .reviews, .other, .muted]
        for id in ids {
            #expect(BucketRecord.bucketID(forKey: BucketRecord.key(for: id)) == id)
        }
        #expect(BucketRecord.bucketID(forKey: "project:") == nil)
        #expect(BucketRecord.bucketID(forKey: "nonsense") == nil)
    }
}

func cacheItem(
    _ id: String,
    project: (id: String, name: String)? = nil,
    issueID: String? = nil,
    minutesAgo: Double = 1
) -> InboxItem {
    InboxItem(
        id: id,
        type: "issueComment",
        category: .issue,
        createdAt: Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60),
        actor: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil),
        title: "Row \(id)",
        message: NotificationMessage(comment: MessageBody(body: "Body \(id)")),
        issueID: issueID,
        projectID: project?.id,
        projectName: project?.name
    )
}

func cachedIssue(_ id: String) -> IssueDetail {
    let author = Person(id: "maya", displayName: "Maya Chen", avatarURL: nil)
    return IssueDetail(
        id: id,
        identifier: "ARC-\(id.count)",
        title: "Issue \(id)",
        url: URL(string: "https://linear.app/northwind/issue/\(id)")!,
        descriptionText: "Steps to reproduce",
        priorityLabel: "High",
        dueDate: "2026-12-05",
        stateName: "In Progress",
        stateType: "started",
        stateColor: "#f2c94c",
        assignee: author,
        labels: [IssueLabel(name: "Bug", color: "#eb5757")],
        projectName: "Atlas",
        teamKey: "ARC",
        comments: [
            IssueComment(
                id: "\(id)-c1",
                body: "First",
                createdAt: Date(timeIntervalSince1970: 1_799_990_000),
                url: nil,
                parentID: nil,
                author: author
            ),
            IssueComment(
                id: "\(id)-c2",
                body: "Reply",
                createdAt: Date(timeIntervalSince1970: 1_799_995_000),
                url: URL(string: "https://linear.app/c2"),
                parentID: "\(id)-c1",
                author: author
            ),
        ]
    )
}
