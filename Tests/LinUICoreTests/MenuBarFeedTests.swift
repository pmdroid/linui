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
        ]
        let ids = Set(MenuBarFeed.latest(items, filter: .reviews).map(\.id))
        #expect(ids == ["pr", "pr-comment", "issue-review", "reason"])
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
