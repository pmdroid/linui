import Foundation
@testable import LinUICore
import Testing

@MainActor
struct InboxRulesStoreTests {
    private let customRule = InboxRule(
        id: "custom",
        name: "Bots",
        conditions: InboxRuleConditions(botActorsOnly: true)
    )

    @Test func startsWithTheBuiltInRuleOn() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        #expect(rules.rules == [InboxRule.teamReviewRequests])
        #expect(rules.rules.first?.isEnabled == true)
        #expect(rules.userID == nil)
    }

    @Test func rulesPersistAcrossLaunches() throws {
        let defaults = try freshDefaults()
        let first = InboxRules(store: InboxRuleStore(defaults: defaults))
        first.claim(userID: "user-1")
        first.setEnabled(false, id: InboxRule.teamReviewRequestsID)
        first.add(customRule)

        let relaunched = InboxRules(store: InboxRuleStore(defaults: defaults))
        #expect(relaunched.userID == "user-1")
        #expect(relaunched.rules.map(\.id) == [InboxRule.teamReviewRequestsID, "custom"])
        #expect(relaunched.rules.first?.isEnabled == false)
        relaunched.claim(userID: "user-1")
        #expect(relaunched.rules.count == 2)
    }

    @Test func anotherUserStartsFromTheDefaults() throws {
        let defaults = try freshDefaults()
        let rules = InboxRules(store: InboxRuleStore(defaults: defaults))
        rules.claim(userID: "user-1")
        rules.add(customRule)
        rules.claim(userID: "user-2")
        #expect(rules.rules == InboxRule.defaults)
        #expect(InboxRuleStore(defaults: defaults).load()?.userID == "user-2")
        #expect(InboxRuleStore(defaults: defaults).load()?.rules == InboxRule.defaults)
    }

    /// Each workspace has its own Linear user: switching back brings that
    /// user's rules back instead of the defaults.
    @Test func switchingWorkspacesKeepsEachUsersRules() throws {
        let defaults = try freshDefaults()
        let rules = InboxRules(store: InboxRuleStore(defaults: defaults))
        rules.claim(userID: "user-1")
        rules.add(customRule)
        rules.showAnyway(id: "row-1")

        rules.claim(userID: "user-2")
        #expect(rules.rules == InboxRule.defaults)
        #expect(rules.shownAnyway.isEmpty)
        rules.setEnabled(false, id: InboxRule.teamReviewRequestsID)

        rules.claim(userID: "user-1")
        #expect(rules.rules.map(\.id) == [InboxRule.teamReviewRequestsID, "custom"])
        #expect(rules.rules.first?.isEnabled == true)
        #expect(rules.shownAnyway == ["row-1"])

        rules.claim(userID: "user-2")
        #expect(rules.rules.first?.isEnabled == false)
        // Every copy is account data that signing out of everything deletes.
        let store = InboxRuleStore(defaults: defaults)
        #expect(LocalAccountData(directories: []).isAccountKey(store.stash.key(for: "user-1")))
        LocalAccountData(directories: []).purge(defaults: defaults)
        #expect(store.stash.take(for: "user-1") == nil)
    }

    @Test func rulesEditedBeforeTheAccountLoadsAreKept() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.add(customRule)
        rules.claim(userID: "user-1")
        #expect(rules.rules.map(\.id) == [InboxRule.teamReviewRequestsID, "custom"])
    }

    @Test func signOutDeletesTheRules() throws {
        let defaults = try freshDefaults()
        let rules = InboxRules(store: InboxRuleStore(defaults: defaults))
        rules.claim(userID: "user-1")
        rules.add(customRule)
        #expect(LocalAccountData(directories: []).isAccountKey(InboxRuleStore.key))

        LocalAccountData(directories: []).purge(defaults: defaults)
        rules.reset()
        #expect(defaults.data(forKey: InboxRuleStore.key) == nil)
        #expect(rules.rules == InboxRule.defaults)
        #expect(InboxRules(store: InboxRuleStore(defaults: defaults)).rules == InboxRule.defaults)
    }

    @Test func builtInRulesCanBeEditedAndTurnedOffButNotDeleted() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.delete(id: InboxRule.teamReviewRequestsID)
        #expect(rules.rules.count == 1)

        var edited = InboxRule.teamReviewRequests
        edited.action = .archive
        edited.name = "Team reviews"
        rules.update(edited)
        #expect(rules.rule(id: InboxRule.teamReviewRequestsID)?.action == .archive)
        rules.restoreBuiltIn(id: InboxRule.teamReviewRequestsID)
        #expect(rules.rules == [InboxRule.teamReviewRequests])

        rules.add(customRule)
        rules.delete(id: "custom")
        #expect(rules.rules == [InboxRule.teamReviewRequests])
    }

    @Test func rulesReorder() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        let second = InboxRule(id: "second", name: "Second", conditions: InboxRuleConditions(labels: ["x"]))
        rules.add(customRule)
        rules.add(second)
        let builtIn = InboxRule.teamReviewRequestsID
        #expect(rules.rules.map(\.id) == [builtIn, "custom", "second"])

        // List's onMove: drag the last row to the top.
        rules.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(rules.rules.map(\.id) == ["second", builtIn, "custom"])
        // Drag the first row below the last one.
        rules.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(rules.rules.map(\.id) == [builtIn, "custom", "second"])

        rules.move(id: "custom", by: -1)
        #expect(rules.rules.map(\.id) == ["custom", builtIn, "second"])
        rules.move(id: "custom", by: -1)
        #expect(rules.rules.map(\.id) == ["custom", builtIn, "second"])
    }

    private func freshDefaults() throws -> UserDefaults {
        let suite = "InboxRulesStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}

/// Muted rows leave the lists, the unread counts and local notifications.
@MainActor
struct InboxControllerRuleTests {
    private let statusRule = InboxRule(
        id: "status",
        name: "Status changes",
        conditions: InboxRuleConditions(notificationTypes: ["issueStatusChanged"])
    )

    @Test func mutedRowsLeaveTheListsAndUnreadCounts() {
        let controller = InboxController(items: rows(), actions: RuleFakeActions(), rules: [statusRule])
        #expect(controller.visibleItems.map(\.id) == ["comment"])
        #expect(controller.outline.all.unreadCount == 1)
        #expect(controller.outline.projects.map(\.id) == [.project("atlas")])
        #expect(controller.outline.projects.first?.unreadCount == 1)
        #expect(controller.ruleOutcome.muted == ["status": "status"])
        // Still reachable for actions and links.
        #expect(controller.item(id: "status") != nil)
        #expect(MenuBarFeed.unreadCount(controller.visibleItems) == 1)

        controller.setRules([])
        #expect(controller.outline.all.unreadCount == 2)
        #expect(controller.visibleItems.count == 2)
    }

    @Test func archiveRulesArchiveOnceWithUndo() async {
        let remote = RuleFakeActions()
        var rule = statusRule
        rule.action = .archive
        let controller = InboxController(items: rows(), actions: remote, undoWindow: .seconds(60))
        controller.setRules([rule])
        #expect(controller.item(id: "status") == nil)
        #expect(controller.undoableArchive?.message == "Rule “Status changes” archived “Title status”")

        await controller.undoArchive()?.value
        #expect(controller.item(id: "status") != nil)
        controller.applyPoll(rows())
        // An undone row is not archived again and shows.
        #expect(await remote.calls == ["archive status", "unarchive status"])
        #expect(Set(controller.visibleItems.map(\.id)) == ["status", "comment"])
    }

    @Test func mutedRowsDoNotAlert() {
        let ledger = NotificationLedger(
            watermark: Date(timeIntervalSince1970: 1_699_990_000),
            seen: [:],
            alerted: [:]
        )
        let items = rows()
        let hidden = InboxRuleEngine.evaluate(items, rules: [statusRule]).hiddenIDs
        let plan = NotificationPlanner.plan(
            items: items,
            ledger: ledger,
            preferences: .standard,
            hiddenIDs: hidden,
            now: Date(timeIntervalSince1970: 1_700_000_100)
        )
        #expect(plan.alerts.map(\.id) == ["comment"])
        // Recorded anyway, so turning the rule off doesn't replay it.
        #expect(plan.ledger.seen["status"] != nil)

        var alerted = plan.ledger
        alerted.alerted["status"] = Date(timeIntervalSince1970: 1_700_000_000)
        let withdraw = NotificationPlanner.plan(
            items: items,
            ledger: alerted,
            preferences: .standard,
            hiddenIDs: hidden,
            now: Date(timeIntervalSince1970: 1_700_000_200)
        )
        #expect(withdraw.withdrawnIDs == ["status"])
    }

    @Test func reviewSyncHidesMutedRowsFromTheBadge() async {
        let fetcher = FixedReviewFetcher(result: ReviewFetchResult(
            reviewRequested: [reviewPull(1, updated: 2), reviewPull(2, updated: 1)],
            authored: [],
            directReviewRequested: [reviewKey(1)]
        ))
        let sync = ReviewQueueSync(fetcher: fetcher, linker: nil, seenStore: nil)
        sync.setRules(InboxRule.defaults)
        await sync.poll()
        #expect(sync.queue.reviewRequested.map(\.pullRequest.key) == [reviewKey(1)])
        #expect(sync.queue.unreadCount == 1)
        #expect(sync.mutedRows.map(\.pullRequest.key) == [reviewKey(2)])

        sync.setRules([])
        #expect(sync.queue.unreadCount == 2)
        #expect(sync.mutedRows.isEmpty)
    }

    private func rows() -> [InboxItem] {
        [
            item(id: "status", type: "issueStatusChanged", projectID: "atlas", minutesAgo: 1),
            item(id: "comment", type: "issueNewComment", projectID: "atlas", minutesAgo: 2),
        ]
    }
}

private actor RuleFakeActions: InboxActionPerforming {
    private(set) var calls: [String] = []

    func setRead(_ read: Bool, notificationID: String) async throws {
        calls.append("read \(read) \(notificationID)")
    }

    func snooze(notificationID: String, until _: Date) async throws {
        calls.append("snooze \(notificationID)")
    }

    func archive(notificationID: String) async throws -> [String] {
        calls.append("archive \(notificationID)")
        return [notificationID]
    }

    func archiveAll(issueID: String) async throws -> [String] {
        calls.append("archiveAll \(issueID)")
        return []
    }

    func unarchive(notificationIDs: [String]) async throws {
        calls.append("unarchive \(notificationIDs.joined(separator: ","))")
    }
}

private struct FixedReviewFetcher: ReviewFetching {
    var result: ReviewFetchResult

    func fetchReviews() async throws -> ReviewFetchResult {
        result
    }
}
