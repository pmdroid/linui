import Foundation
@testable import LinUICore
import Testing

/// The Muted bucket (PAS-3048): rows a mute rule hides leave All, the
/// projects and Reviews, and their unread counts, and are listed in Muted.
struct MutedOrganizerTests {
    @Test func mutedRowsGoOnlyToMuted() throws {
        let outline = InboxOrganizer.outline(
            for: [
                item(id: "kept", projectID: "atlas", projectName: "Atlas", minutesAgo: 1),
                item(id: "hushed", projectID: "atlas", projectName: "Atlas", minutesAgo: 2),
                item(id: "pr", category: .pullRequest, pullRequestID: "p1", minutesAgo: 3),
            ],
            muted: [
                item(id: "hushed", projectID: "atlas", projectName: "Atlas", minutesAgo: 2),
                item(id: "pr", category: .pullRequest, pullRequestID: "p1", minutesAgo: 3),
            ]
        )
        #expect(outline.all.items.map(\.id) == ["kept"])
        #expect(outline.all.unreadCount == 1)
        #expect(try #require(outline.projects.first).items.map(\.id) == ["kept"])
        #expect(outline.projects.first?.unreadCount == 1)
        #expect(outline.reviews == nil)
        #expect(outline.muted.id == .muted)
        #expect(outline.muted.name == "Muted")
        #expect(outline.muted.items.map(\.id) == ["hushed", "pr"])
        #expect(outline.bucket(id: .muted) == outline.muted)
        #expect(outline.bucketID(containing: "hushed") == .muted)
        #expect(outline.bucketID(containing: "kept") == .project("atlas"))
    }

    @Test func mutedIsAlwaysPresentEvenWhenEmpty() {
        let outline = InboxOrganizer.outline(for: [item(id: "a")])
        #expect(outline.muted.items.isEmpty)
        #expect(outline.muted.unreadCount == 0)
        #expect(outline.bucket(id: .muted)?.items.isEmpty == true)
        #expect(outline.bucketID(containing: "missing") == nil)
    }

    @Test func mutedBucketIsNewestFirst() {
        let outline = InboxOrganizer.outline(
            for: [],
            muted: [item(id: "old", minutesAgo: 9), item(id: "new", minutesAgo: 1)]
        )
        #expect(outline.muted.items.map(\.id) == ["new", "old"])
    }

    @Test func mutedBucketKeyRoundTrips() {
        #expect(BucketRecord.key(for: .muted) == "muted")
        #expect(BucketRecord.bucketID(forKey: "muted") == .muted)
    }
}

/// Acceptance criteria of PAS-3048, against the controller and the Reviews sync.
@MainActor
struct MutedBucketTests {
    /// Mutes review requests from one person. Linear's review-request rows
    /// can be muted this way, though the built-in team rule can't classify them.
    private let reviewsFromBot = InboxRule(
        id: "reviews-from-bot",
        name: "Review requests from Renovate",
        conditions: InboxRuleConditions(
            kinds: [.reviewRequested],
            actors: [InboxRuleReference(id: "actor", name: "Renovate")]
        )
    )

    @Test func mutedLinearReviewRequestLeavesAllAndReviewsForMuted() {
        let controller = InboxController(items: rows(), actions: MutedFakeActions(), rules: [reviewsFromBot])
        #expect(controller.outline.all.items.map(\.id) == ["comment"])
        #expect(controller.outline.reviews == nil)
        #expect(controller.outline.all.unreadCount == 1)
        #expect(controller.outline.muted.items.map(\.id) == ["review-a", "review-b"])
        #expect(controller.visibleItems.map(\.id) == ["comment"])
        // Muted rows still open with their full message.
        #expect(controller.item(id: "review-a")?.message.comment?.body == "Snippet")
    }

    @Test func mutedTeamReviewRequestLeavesReviewsForMuted() async {
        let sync = ReviewQueueSync(fetcher: teamFetcher(), linker: nil, seenStore: nil)
        sync.setRules(InboxRule.defaults)
        await sync.poll()
        #expect(sync.queue.reviewRequested.map(\.pullRequest.key) == [reviewKey(1)])
        #expect(sync.queue.unreadCount == 1)
        #expect(sync.mutedRows.map(\.pullRequest.key) == [reviewKey(2), reviewKey(3)])
        let teamRowID = "reviewRequested:northwind/atlas#2"
        #expect(sync.mutedRuleIDs[teamRowID] == InboxRule.teamReviewRequestsID)

        let muted = MutedInbox(
            notifications: [],
            notificationRules: [:],
            reviews: sync.mutedRows,
            reviewRules: sync.mutedRuleIDs,
            rules: InboxRule.defaults
        )
        #expect(muted.count == 2)
        #expect(muted.entry(id: teamRowID)?.review?.route == .teamOnly)
        #expect(muted.rule(for: teamRowID)?.isBuiltIn == true)
    }

    @Test func showingOneLinearRowAnywayKeepsTheRuleForOthers() {
        let controller = InboxController(items: rows(), actions: MutedFakeActions(), rules: [reviewsFromBot])
        controller.setRules([reviewsFromBot], exceptions: ["review-a"])
        #expect(Set(controller.outline.all.items.map(\.id)) == ["comment", "review-a"])
        #expect(controller.outline.reviews?.items.map(\.id) == ["review-a"])
        #expect(controller.outline.all.unreadCount == 2)
        #expect(controller.outline.muted.items.map(\.id) == ["review-b"])
        #expect(controller.rules.first?.isEnabled == true)
    }

    @Test func showingOneReviewRowAnywayKeepsTheRuleForOthers() async {
        let sync = ReviewQueueSync(fetcher: teamFetcher(), linker: nil, seenStore: nil)
        sync.setRules(InboxRule.defaults)
        await sync.poll()
        sync.setRules(InboxRule.defaults, exceptions: ["reviewRequested:northwind/atlas#2"])
        #expect(sync.queue.reviewRequested.map(\.pullRequest.key).sorted { $0.number < $1.number }
            == [reviewKey(1), reviewKey(2)])
        #expect(sync.queue.unreadCount == 2)
        #expect(sync.mutedRows.map(\.pullRequest.key) == [reviewKey(3)])
    }

    @Test func turningTheRuleOffEmptiesMuted() {
        let controller = InboxController(items: rows(), actions: MutedFakeActions(), rules: [reviewsFromBot])
        var off = reviewsFromBot
        off.isEnabled = false
        controller.setRules([off])
        #expect(controller.outline.muted.items.isEmpty)
        #expect(controller.outline.all.unreadCount == 3)
    }

    @Test func archivingAMutedRowTakesItOutOfMuted() async {
        let remote = MutedFakeActions()
        let controller = InboxController(
            items: rows(),
            actions: remote,
            rules: [reviewsFromBot],
            undoWindow: .seconds(60)
        )
        await controller.archive(id: "review-a")?.value
        #expect(controller.outline.muted.items.map(\.id) == ["review-b"])
        #expect(await remote.calls == ["archive review-a"])
    }

    @Test func openingAMutedReviewRowMarksItSeen() async {
        let sync = ReviewQueueSync(fetcher: teamFetcher(), linker: nil, seenStore: nil)
        sync.setRules(InboxRule.defaults)
        await sync.poll()
        let rowID = "reviewRequested:northwind/atlas#2"
        #expect(sync.mutedRows.first { $0.id == rowID }?.isUnread == true)
        sync.markSeen(rowID: rowID)
        #expect(sync.mutedRows.first { $0.id == rowID }?.isUnread == false)
    }

    private func rows() -> [InboxItem] {
        [
            item(id: "comment", type: "issueNewComment", projectID: "atlas", minutesAgo: 1),
            item(id: "review-a", type: "pullRequestReviewRequested", category: .pullRequest, minutesAgo: 2),
            item(id: "review-b", type: "pullRequestReviewRequested", category: .pullRequest, minutesAgo: 3),
        ]
    }

    /// #1 asks me directly, #2 and #3 only my team.
    private func teamFetcher() -> MutedReviewFetcher {
        MutedReviewFetcher(result: ReviewFetchResult(
            reviewRequested: [
                reviewPull(1, updated: 3),
                reviewPull(2, updated: 2),
                reviewPull(3, updated: 1),
            ],
            authored: [],
            directReviewRequested: [reviewKey(1)]
        ))
    }
}

/// Grouping and selection in the Muted list.
struct MutedInboxTests {
    private let first = InboxRule(
        id: "first",
        name: "First",
        conditions: InboxRuleConditions(notificationTypes: ["issueStatusChanged"])
    )
    private let second = InboxRule(
        id: "second",
        name: "",
        conditions: InboxRuleConditions(notificationTypes: ["issueNewComment"])
    )

    @Test func groupsFollowRuleOrderAndMixBothSources() {
        let muted = sample()
        #expect(muted.groups.map(\.ruleID) == ["first", "second", InboxRule.teamReviewRequestsID])
        #expect(muted.groups.map(\.name) == ["First", "Untitled rule", InboxRule.teamReviewRequests.name])
        #expect(muted.groups.first?.entries.map(\.id) == ["a", "c"])
        #expect(muted.count == 4)
        #expect(muted.unreadCount == 3)
        #expect(muted.entries.first?.id == "reviewRequested:northwind/atlas#5")
        #expect(muted.orderedEntries(.byRule).map(\.id)
            == ["a", "c", "b", "reviewRequested:northwind/atlas#5"])
    }

    @Test func rowsOfARemovedRuleStillShow() {
        let muted = MutedInbox(
            notifications: [item(id: "a")],
            notificationRules: ["a": "gone"],
            rules: []
        )
        #expect(muted.groups.map(\.name) == ["Removed rule"])
        #expect(muted.rule(for: "a") == nil)
    }

    @Test func selectionMovesToTheNextRowInListOrder() {
        let muted = sample()
        #expect(muted.next(after: "a", mode: .byRule, removing: ["a"]) == "c")
        #expect(muted.next(after: "c", mode: .byRule, removing: ["a", "c"]) == "b")
        #expect(muted.next(after: "b", mode: .byRule, removing: ["b", "reviewRequested:northwind/atlas#5"])
            == "c")
        #expect(muted.next(after: "b", mode: .byRule, removing: ["a"]) == "b")
        #expect(MutedInbox.empty.next(after: "x", mode: .all, removing: ["x"]) == nil)
    }

    @Test func explanationsNameWhatTheRuleMatches() {
        #expect(InboxRule.teamReviewRequests.mutedExplanation.contains("CODEOWNERS"))
        #expect(first.mutedExplanation.contains("issueStatusChanged"))
    }

    private func sample() -> MutedInbox {
        let teamRow = ReviewRow(
            pullRequest: reviewPull(5, updated: 500_000),
            tab: .reviewRequested,
            route: .teamOnly
        )
        return MutedInbox(
            notifications: [
                item(id: "a", minutesAgo: 1),
                item(id: "b", minutesAgo: 2, read: true),
                item(id: "c", minutesAgo: 3),
                item(id: "not-muted", minutesAgo: 4),
            ],
            notificationRules: ["a": "first", "b": "second", "c": "first"],
            reviews: [teamRow],
            reviewRules: [teamRow.id: InboxRule.teamReviewRequestsID],
            rules: [first, second] + InboxRule.defaults
        )
    }
}

/// Show anyway is saved with the rules and scoped to the account.
@MainActor
struct MutedExceptionStoreTests {
    @Test func showAnywayPersistsAndKeepsTheRuleOn() throws {
        let defaults = try freshDefaults()
        let rules = InboxRules(store: InboxRuleStore(defaults: defaults))
        rules.claim(userID: "user-1")
        rules.showAnyway(id: "n-1")
        rules.showAnyway(id: "n-1")
        #expect(rules.shownAnyway == ["n-1"])
        #expect(rules.rules.allSatisfy { $0.isEnabled })

        let relaunched = InboxRules(store: InboxRuleStore(defaults: defaults))
        #expect(relaunched.exceptions == ["n-1"])
    }

    @Test func anotherUserAndSignOutDropTheExceptions() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.claim(userID: "user-1")
        rules.showAnyway(id: "n-1")
        rules.claim(userID: "user-2")
        #expect(rules.exceptions.isEmpty)
        rules.showAnyway(id: "n-2")
        rules.reset()
        #expect(rules.exceptions.isEmpty)
    }

    @Test func onlyTheNewestExceptionsAreKept() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        for index in 0 ... InboxRules.exceptionLimit {
            rules.showAnyway(id: "n-\(index)")
        }
        #expect(rules.shownAnyway.count == InboxRules.exceptionLimit)
        #expect(rules.shownAnyway.first == "n-1")
    }

    @Test func rulesSavedBeforeExceptionsStillLoad() throws {
        let defaults = try freshDefaults()
        let old = #"{"version":1,"userID":"user-1","rules":[]}"#
        defaults.set(Data(old.utf8), forKey: InboxRuleStore.key)
        let snapshot = try #require(InboxRuleStore(defaults: defaults).load())
        #expect(snapshot.userID == "user-1")
        #expect(snapshot.exceptions.isEmpty)
    }

    private func freshDefaults() throws -> UserDefaults {
        let suite = "MutedExceptionStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}

private actor MutedFakeActions: InboxActionPerforming {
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

private struct MutedReviewFetcher: ReviewFetching {
    var result: ReviewFetchResult

    func fetchReviews() async throws -> ReviewFetchResult {
        result
    }
}
