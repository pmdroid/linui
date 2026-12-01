import Foundation
@testable import LinUICore
import Testing

struct MenuBarFeedTests {
    @Test func latestIsNewestFirstAndCappedAtTheLimit() {
        let items = (0 ..< 12).map { feedItem("n\($0)", minutesAgo: $0) }.shuffled()
        let latest = MenuBarFeed.latest(items, filter: .all)
        #expect(latest.count == MenuBarFeed.defaultLimit)
        #expect(latest.map(\.id) == (0 ..< 8).map { "n\($0)" })
        #expect(MenuBarFeed.latest(items, filter: .all, limit: 3).map(\.id) == ["n0", "n1", "n2"])
        #expect(MenuBarFeed.latest(items, filter: .all, limit: -1).isEmpty)
    }

    @Test func sameTimeRowsAreOrderedByIDLikeTheSidebar() {
        let items = [feedItem("b"), feedItem("a")]
        #expect(MenuBarFeed.latest(items, filter: .all).map(\.id) == ["a", "b"])
        #expect(MenuBarFeed.latest(items, filter: .all).map(\.id)
            == InboxOrganizer.outline(for: items).all.items.map(\.id))
    }

    @Test func mentionsFilterUsesLinearsReasonThenTheKind() {
        let items = [
            feedItem("issue", type: "issueMention"),
            feedItem("comment", type: "issueCommentMention"),
            feedItem("document", type: "documentMention", category: .document),
            feedItem("reason", type: "somethingNew", reason: "mentions"),
            feedItem("plain", type: "issueComment"),
            feedItem("prompt", type: "projectUpdateMentionPrompt", category: .project),
            feedItem("review", type: "pullRequestReviewRequested", category: .pullRequest),
            feedItem("read-mention", type: "issueMention", unread: false),
        ]
        let ids = Set(MenuBarFeed.latest(items, filter: .mentions).map(\.id))
        #expect(ids == ["issue", "comment", "document", "reason"])
    }

    @Test func reviewsFilterKeepsReviewRequestsAndEveryPullRequestRow() {
        let items = [
            feedItem("pr", type: "pullRequestReviewRequested", category: .pullRequest),
            feedItem("pr-comment", type: "pullRequestComment", category: .pullRequest),
            feedItem("issue-review", type: "issueReviewRequested"),
            feedItem("reason", type: "somethingNew", reason: "reviews"),
            feedItem("mention", type: "issueMention"),
            feedItem("read-pr", type: "pullRequestReviewRequested", category: .pullRequest, unread: false),
        ]
        let ids = Set(MenuBarFeed.latest(items, filter: .reviews).map(\.id))
        #expect(ids == ["pr", "pr-comment", "issue-review", "reason"])
    }

    /// The popover lists only unread rows (PAS-3083); the main window still
    /// lists read ones.
    @Test func latestLeavesOutReadRows() {
        let items = (0 ..< 20).map { feedItem("n\($0)", unread: $0 % 3 != 0, minutesAgo: $0) }
        let latest = MenuBarFeed.latest(items, filter: .all)
        #expect(latest.allSatisfy { $0.isUnread })
        #expect(latest.map(\.id) == ["n1", "n2", "n4", "n5", "n7", "n8", "n10", "n11"])
        // The newest row is read, so it is not listed even though it is newest.
        #expect(!latest.contains { $0.id == "n0" })
        #expect(MenuBarFeed.latest(items.map(readCopy), filter: .all).isEmpty)
        for filter in MenuBarFilter.allCases {
            #expect(MenuBarFeed.unread(items, filter: filter)
                .allSatisfy { $0.isUnread && filter.matches($0) })
        }
    }

    /// The list, the header count, Mark all read and the badge all draw from
    /// the same unread set; the list is that set's newest rows, capped.
    @Test func theListTheHeaderCountAndTheBadgeShareOneUnreadSet() {
        var items = (0 ..< 20).map { feedItem("n\($0)", unread: $0 % 3 != 0, minutesAgo: $0) }
        items.append(feedItem("mention", type: "issueMention", minutesAgo: 30))
        items.append(feedItem("read-mention", type: "issueMention", unread: false, minutesAgo: 31))
        for filter in MenuBarFilter.allCases {
            let unread = Set(MenuBarFeed.unreadIDs(items, filter: filter))
            let latest = MenuBarFeed.latest(items, filter: filter)
            #expect(MenuBarFeed.unreadCount(items, filter: filter) == unread.count)
            #expect(Set(latest.map(\.id)).isSubset(of: unread))
            #expect(latest.count == min(unread.count, MenuBarFeed.defaultLimit))
        }
        #expect(MenuBarFeed.unreadCount(items) == MenuBarFeed.unreadIDs(items, filter: .all).count)
        #expect(MenuBarFeed.unreadCount(items) == 14)
    }

    @Test func theEmptyStateSaysAllCaughtUp() {
        #expect(MenuBarFeed.caughtUpTitle == "All caught up")
        #expect(MenuBarFilter.all.caughtUpDetail == "No unread notifications.")
        #expect(MenuBarFilter.mentions.caughtUpDetail == "No unread mentions.")
        #expect(MenuBarFilter.reviews.caughtUpDetail == "No unread review requests.")
    }

    /// Rows stay put while the pointer is over the list, showing their
    /// current state, and the ones that left go once it leaves.
    @Test func rowsUnderThePointerStayUntilItLeaves() {
        let shown = [feedItem("a"), feedItem("b", minutesAgo: 1), feedItem("c", minutesAgo: 2)]
        // "a" was read and "b" archived meanwhile; "d" is new.
        let current = [readCopy(shown[0]), shown[2], feedItem("d", minutesAgo: 3)]
        let latest = MenuBarFeed.latest(current, filter: .all)
        #expect(latest.map(\.id) == ["c", "d"])

        let held = MenuBarFeed.rows(latest: latest, pinned: shown, current: current)
        #expect(held.map(\.id) == ["a", "b", "c"])
        #expect(held[0].isUnread == false)
        #expect(held[1].isUnread)

        #expect(MenuBarFeed.rows(latest: latest, pinned: nil, current: current).map(\.id) == ["c", "d"])
    }

    @Test func badgeCountIsTheWholeInboxUnreadTotal() {
        let items = (0 ..< 20).map { feedItem("n\($0)", unread: $0 % 3 != 0, minutesAgo: $0) }
        let unread = MenuBarFeed.unreadCount(items)
        #expect(unread == 13)
        #expect(unread == InboxOrganizer.outline(for: items).all.unreadCount)
        #expect(MenuBarFeed.badgeText(unreadCount: unread) == "13")
    }

    @Test func sampleWorkspaceBadgeMatchesTheSidebarAllCount() {
        let items = SampleWorkspace.items
        #expect(MenuBarFeed.unreadCount(items) == InboxOrganizer.outline(for: items).all.unreadCount)
    }

    @Test func badgeTextHidesZeroAndCapsAt99() {
        #expect(MenuBarFeed.badgeText(unreadCount: 0) == nil)
        #expect(MenuBarFeed.badgeText(unreadCount: -2) == nil)
        #expect(MenuBarFeed.badgeText(unreadCount: 1) == "1")
        #expect(MenuBarFeed.badgeText(unreadCount: 99) == "99")
        #expect(MenuBarFeed.badgeText(unreadCount: 100) == "99+")
    }

    @Test func accessibilityLabelCountsUnread() {
        #expect(MenuBarFeed.accessibilityLabel(unreadCount: 0) == "LinUI, no unread notifications")
        #expect(MenuBarFeed.accessibilityLabel(unreadCount: 1) == "LinUI, 1 unread notification")
        #expect(MenuBarFeed.accessibilityLabel(unreadCount: 4) == "LinUI, 4 unread notifications")
    }

    @Test func markAllReadTargetsEveryUnreadRowInTheFilterNotOnlyTheListedOnes() {
        var items = (0 ..< 12).map { feedItem("n\($0)", minutesAgo: $0) }
        items.append(feedItem("old-mention", type: "issueMention", minutesAgo: 600))
        items.append(feedItem("read-mention", type: "issueMention", unread: false))
        #expect(MenuBarFeed.unreadIDs(items, filter: .all).count == 13)
        #expect(MenuBarFeed.unreadIDs(items, filter: .mentions) == ["old-mention"])
        #expect(MenuBarFeed.unreadCount(items, filter: .mentions) == 1)
        #expect(MenuBarFeed.unreadIDs(items, filter: .reviews).isEmpty)
    }

    @Test func openingThePopoverRefreshesOnlyStaleRows() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(MenuBarFeed.shouldRefreshOnOpen(lastSyncedAt: nil, now: now))
        #expect(!MenuBarFeed.shouldRefreshOnOpen(lastSyncedAt: now.addingTimeInterval(-29), now: now))
        #expect(MenuBarFeed.shouldRefreshOnOpen(lastSyncedAt: now.addingTimeInterval(-30), now: now))
        #expect(MenuBarFeed.shouldRefreshOnOpen(lastSyncedAt: now.addingTimeInterval(-300), now: now))
    }
}

/// "Mark all read" goes through the shared controller, so the badge, the
/// popover and the main window change together.
@MainActor
struct MarkAllReadTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func marksEveryUnreadRowInOneChangeBeforeLinearAnswers() async {
        let remote = BatchActions()
        await remote.hold()
        let controller = makeController(remote)
        #expect(MenuBarFeed.unreadCount(controller.items) == 3)

        let task = controller.markRead(ids: ["a", "seen", "b", "a", "c"])
        #expect(MenuBarFeed.unreadCount(controller.items) == 0)
        #expect(MenuBarFeed.latest(controller.visibleItems, filter: .all).isEmpty)
        #expect(controller.outline.all.unreadCount == 0)
        #expect(controller.item(id: "a")?.readAt == now)

        await remote.release()
        await task?.value
        #expect(await remote.batches == [["a", "b", "c"]])
        #expect(controller.state.pending.isEmpty)
        #expect(MenuBarFeed.unreadCount(controller.items) == 0)
    }

    @Test func nothingUnreadSendsNothing() async {
        let remote = BatchActions()
        let controller = makeController(remote)
        #expect(controller.markRead(ids: ["seen", "missing"]) == nil)
        #expect(await remote.batches.isEmpty)
    }

    @Test func aFailureBringsEveryRowBackAndSaysHowMany() async {
        let remote = BatchActions(failing: true)
        var refreshes = 0
        let controller = InboxController(
            items: rows(),
            actions: remote,
            now: { [now] in now },
            onConfirmed: { refreshes += 1 }
        )
        await controller.markRead(ids: ["a", "b"])?.value
        #expect(MenuBarFeed.unreadCount(controller.items) == 3)
        #expect(controller.failure?.message == "Couldn’t mark 2 notifications as read. Linear said no.")
        #expect(refreshes == 0)
    }

    @Test func theDefaultBatchMarksEachRowLikeTheSampleInbox() async throws {
        let inbox = SampleInbox(items: rows(), now: { [now] in now })
        try await inbox.markRead(notificationIDs: ["a", "c"])
        let unread = try await inbox.fetchInbox().items.filter(\.isUnread).map(\.id)
        #expect(unread == ["b"])
    }

    private func makeController(_ remote: BatchActions) -> InboxController {
        InboxController(items: rows(), actions: remote, now: { [now] in now })
    }

    private func rows() -> [InboxItem] {
        [
            feedItem("a"),
            feedItem("b", minutesAgo: 1),
            feedItem("c", minutesAgo: 2),
            feedItem("seen", unread: false),
        ]
    }
}

/// The popover reads the shared controller's visible rows, so a row read or
/// archived anywhere leaves the popover and the badge at once, and stale
/// Linear polls do not bring it back (PAS-3072 settling, PAS-3083).
@MainActor
struct MenuBarFeedSettlingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aJustReadRowStaysOutAcrossStalePolls() async {
        let controller = makeController()
        #expect(listed(controller) == ["a", "b", "c"])
        await controller.setRead(true, id: "a")?.value
        for _ in 0 ..< 3 {
            controller.applyPoll(rows())
            #expect(listed(controller) == ["b", "c"])
            #expect(badge(controller) == 2)
        }
    }

    @Test func aJustArchivedRowStaysOutAcrossStalePolls() async {
        let controller = makeController()
        await controller.archive(id: "b")?.value
        for _ in 0 ..< 3 {
            controller.applyPoll(rows())
            #expect(listed(controller) == ["a", "c"])
            #expect(badge(controller) == 2)
        }
    }

    /// Optimistic: the row leaves before Linear answers.
    @Test func aReadRowLeavesBeforeLinearAnswers() async {
        let remote = BatchActions()
        await remote.hold()
        let controller = makeController(remote)
        let task = controller.markRead(ids: MenuBarFeed.unreadIDs(controller.visibleItems, filter: .all))
        #expect(listed(controller).isEmpty)
        #expect(badge(controller) == 0)
        #expect(MenuBarFeed.badgeText(unreadCount: badge(controller)) == nil)
        controller.applyPoll(rows())
        #expect(listed(controller).isEmpty)
        await remote.release()
        await task?.value
        controller.applyPoll(rows())
        #expect(listed(controller).isEmpty)
    }

    /// Muted rows count nowhere: not in the list, not in the badge.
    @Test func theBadgeCountsTheListedSetNotMutedRows() {
        let rule = InboxRule(
            id: "status",
            name: "Status changes",
            conditions: InboxRuleConditions(notificationTypes: ["issueStatusChanged"])
        )
        var all = rows()
        all.append(feedItem("muted", type: "issueStatusChanged", minutesAgo: 3))
        let controller = InboxController(
            items: all,
            actions: BatchActions(),
            rules: [rule],
            now: { [now] in now }
        )
        #expect(MenuBarFeed.unreadCount(controller.items) == 4)
        #expect(listed(controller) == ["a", "b", "c"])
        #expect(badge(controller) == 3)
        #expect(badge(controller) == controller.outline.all.unreadCount)
    }

    /// The main window still lists the read row.
    @Test func theMainWindowKeepsReadRows() async {
        let controller = makeController()
        await controller.setRead(true, id: "a")?.value
        #expect(controller.outline.all.items.map(\.id).contains("a"))
        #expect(!listed(controller).contains("a"))
    }

    private func listed(_ controller: InboxController) -> [String] {
        MenuBarFeed.latest(controller.visibleItems, filter: .all).map(\.id)
    }

    /// What `AppInbox.unreadCount` shows in the menu bar.
    private func badge(_ controller: InboxController) -> Int {
        MenuBarFeed.unreadCount(controller.visibleItems)
    }

    private func makeController(_ remote: BatchActions = BatchActions()) -> InboxController {
        InboxController(items: rows(), actions: remote, now: { [now] in now })
    }

    private func rows() -> [InboxItem] {
        [
            feedItem("a"),
            feedItem("b", minutesAgo: 1),
            feedItem("c", minutesAgo: 2),
            feedItem("seen", unread: false),
        ]
    }
}

private struct BatchFailed: LocalizedError {
    var errorDescription: String? {
        "Linear said no."
    }
}

/// Records "Mark all read" batches. `hold()` makes them wait until `release()`.
private actor BatchActions: InboxActionPerforming {
    private(set) var batches: [[String]] = []
    private let failing: Bool
    private var holding = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(failing: Bool = false) {
        self.failing = failing
    }

    func hold() {
        holding = true
    }

    func release() {
        holding = false
        let resumed = waiting
        waiting = []
        resumed.forEach { $0.resume() }
    }

    func markRead(notificationIDs: [String]) async throws {
        batches.append(notificationIDs)
        if holding {
            await withCheckedContinuation { waiting.append($0) }
        }
        if failing {
            throw BatchFailed()
        }
    }

    func setRead(_: Bool, notificationID _: String) async throws {}
    func snooze(notificationID _: String, until _: Date) async throws {}
    func archive(notificationID: String) async throws -> [String] {
        [notificationID]
    }

    func archiveAll(issueID _: String) async throws -> [String] {
        []
    }

    func unarchive(notificationIDs _: [String]) async throws {}
}

private func feedItem(
    _ id: String,
    type: String = "issueComment",
    category: InboxCategory = .issue,
    unread: Bool = true,
    minutesAgo: Int = 0,
    reason: String? = nil
) -> InboxItem {
    let created = Date(timeIntervalSince1970: 1_700_000_000 - TimeInterval(minutesAgo * 60))
    return InboxItem(
        id: id,
        type: type,
        category: category,
        notificationCategory: reason,
        readAt: unread ? nil : created,
        createdAt: created,
        actor: Person(id: "actor", displayName: "Maya Chen", avatarURL: nil),
        title: "Title \(id)"
    )
}

private func readCopy(_ item: InboxItem) -> InboxItem {
    var item = item
    item.readAt = item.createdAt
    return item
}
