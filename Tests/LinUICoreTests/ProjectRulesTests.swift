import Foundation
@testable import LinUICore
import Testing

/// PAS-3086: muting and hiding a project from the sidebar, through the
/// inbox rules.
@MainActor
struct ProjectRulesTests {
    private let atlas = InboxRuleReference(id: "atlas", name: "Atlas")
    private let boreal = InboxRuleReference(id: "boreal", name: "Boreal")
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: Mute durations

    @Test func oneHourMuteEndsAfterAnHour() throws {
        let clock = TestClock(start)
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()), now: clock.read)
        rules.muteProject(atlas, for: .oneHour)
        #expect(rules.projectState.isMuted("atlas"))
        #expect(rules.projectState.muteEnd("atlas") == start.addingTimeInterval(3600))

        clock.advance(by: 3599)
        rules.pruneExpired()
        #expect(rules.projectState.isMuted("atlas"))

        clock.advance(by: 1)
        // Past the end the engine already ignores the rule, then pruning deletes it.
        #expect(!rules.projectState.isMuted("atlas"))
        rules.pruneExpired()
        #expect(rules.rule(id: InboxRule.projectRuleID(action: .silence, projectID: "atlas")) == nil)
        #expect(rules.rules == InboxRule.defaults)
    }

    @Test func untilTomorrowEndsAtNineTheNextMorning() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let clock = TestClock(start)
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()), now: clock.read)
        rules.muteProject(atlas, for: .untilTomorrow, calendar: calendar)
        let end = try #require(rules.projectState.muteEnd("atlas"))
        #expect(end == SnoozePreset.tomorrow.date(from: start, calendar: calendar))
        #expect(calendar.component(.hour, from: end) == 9)
    }

    @Test func foreverHasNoEnd() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.muteProject(atlas, for: .forever)
        #expect(rules.projectState.isMuted("atlas"))
        #expect(rules.projectState.muteEnd("atlas") == nil)
        #expect(rules.nextExpiry == nil)
        #expect(ProjectMuteDuration.forever.expiry(from: start) == nil)
    }

    /// The timer deletes the rule on its own: no relaunch, no poll.
    @Test func anExpiredMuteRemovesItselfWithoutARelaunch() async throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.add(InboxRule(
            id: "short",
            name: "Short mute",
            action: .silence,
            conditions: InboxRuleConditions(projects: [atlas]),
            expiresAt: Date().addingTimeInterval(0.3)
        ))
        #expect(rules.projectState.isMuted("atlas"))
        let deadline = Date().addingTimeInterval(15)
        while rules.rule(id: "short") != nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(rules.rule(id: "short") == nil)
        #expect(!rules.projectState.isMuted("atlas"))
    }

    @Test func aNewMuteReplacesTheEarlierOne() throws {
        let clock = TestClock(start)
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()), now: clock.read)
        rules.add(InboxRule(
            id: "mine",
            name: "Quiet projects",
            action: .silence,
            conditions: InboxRuleConditions(projects: [atlas, boreal])
        ))
        rules.muteProject(atlas, for: .oneHour)
        // Atlas left the forever rule, so the hour really ends it.
        #expect(rules.rule(id: "mine")?.conditions.projects == [boreal])
        #expect(rules.projectState.muteEnd("atlas") == start.addingTimeInterval(3600))
        #expect(rules.projectState.isMuted("boreal"))

        rules.unmuteProject(id: "boreal")
        #expect(rules.rule(id: "mine") == nil)
        #expect(!rules.projectState.isMuted("boreal"))
    }

    // MARK: Counts, lists and the menu bar

    @Test func countsExcludeMutedAndHiddenProjects() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.muteProject(atlas, for: .forever)
        rules.hideProject(boreal)
        let controller = InboxController(items: rows(), actions: ProjectFakeActions(), rules: rules.rules)
        let outline = controller.outline

        // All lists the muted project's rows but doesn't count them; the
        // hidden project's rows are only in Muted.
        #expect(outline.all.items.map(\.id) == ["core-1", "atlas-1", "atlas-2", "core-2"])
        #expect(outline.all.unreadCount == 2)
        #expect(outline.all.isSilenced("atlas-1"))
        #expect(!outline.projects.contains { $0.id == .project("boreal") })
        #expect(outline.muted.items.map(\.id) == ["boreal-1"])

        let atlasBucket = try #require(outline.bucket(id: .project("atlas")))
        #expect(atlasBucket.unreadCount == 0)
        #expect(try #require(outline.bucket(id: .project("core"))).unreadCount == 2)

        // Menu bar: the list and the badge.
        #expect(controller.attentionItems.map(\.id).sorted() == ["core-1", "core-2"])
        #expect(MenuBarFeed.unreadCount(controller.attentionItems) == 2)
        #expect(MenuBarFeed.latest(controller.attentionItems, filter: .all).map(\.id) == ["core-1", "core-2"])

        // Alerts and triage skip both.
        #expect(controller.ruleOutcome.quietIDs == ["atlas-1", "atlas-2", "boreal-1"])
        let baseline = NotificationPlanner.plan(
            items: [],
            ledger: .empty,
            preferences: .standard,
            now: start.addingTimeInterval(-3600)
        ).ledger
        let plan = NotificationPlanner.plan(
            items: rows(),
            ledger: baseline,
            preferences: .standard,
            hiddenIDs: controller.ruleOutcome.quietIDs,
            now: start.addingTimeInterval(60)
        )
        #expect(Set(plan.alerts.map(\.id)) == ["core-1", "core-2"])
    }

    @Test func selectingAMutedProjectStillListsItsNotifications() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.muteProject(atlas, for: .oneHour)
        let controller = InboxController(items: rows(), actions: ProjectFakeActions(), rules: rules.rules)
        let bucket = try #require(controller.outline.bucket(id: .project("atlas")))
        #expect(bucket.items.map(\.id) == ["atlas-1", "atlas-2"])
        #expect(bucket.silencedIDs == ["atlas-1", "atlas-2"])
        #expect(controller.outline.bucketID(containing: "atlas-1") == .project("atlas"))
        #expect(controller.visibleItems.contains { $0.id == "atlas-1" })
    }

    @Test func aHiddenProjectCanBeRestored() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        let controller = InboxController(items: rows(), actions: ProjectFakeActions(), rules: rules.rules)
        rules.hideProject(boreal)
        controller.setRules(rules.rules)
        #expect(rules.projectState.hidden == [boreal])
        #expect(controller.outline.bucket(id: .project("boreal")) == nil)
        #expect(!controller.outline.all.items.contains { $0.id == "boreal-1" })

        rules.unhideProject(id: "boreal")
        controller.setRules(rules.rules)
        #expect(rules.projectState.hidden.isEmpty)
        #expect(controller.outline.bucket(id: .project("boreal"))?.unreadCount == 1)
        #expect(controller.outline.all.items.contains { $0.id == "boreal-1" })
        #expect(rules.rules == InboxRule.defaults)
    }

    /// Hide wins over mute whatever the order; unhiding leaves it muted.
    @Test func unhidingAMutedProjectKeepsItMuted() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.hideProject(atlas)
        rules.muteProject(atlas, for: .forever)
        let controller = InboxController(items: rows(), actions: ProjectFakeActions(), rules: rules.rules)
        #expect(controller.outline.muted.items.map(\.id) == ["atlas-1", "atlas-2"])

        rules.unhideProject(id: "atlas")
        controller.setRules(rules.rules)
        #expect(rules.projectState.isMuted("atlas"))
        #expect(controller.outline.bucket(id: .project("atlas"))?.items.count == 2)
        #expect(controller.outline.all.unreadCount == 3)
    }

    @Test func silenceRulesLeaveTheReviewsBucketAlone() {
        let rule = InboxRule(
            name: "Quiet",
            action: .silence,
            conditions: InboxRuleConditions(kinds: [.reviewRequested])
        )
        #expect(InboxRuleEngine.firstHidingMatch(
            InboxRuleSubject(source: .github, kind: .reviewRequested),
            rules: [rule]
        ) == nil)
        #expect(InboxRuleEngine.filter(ReviewQueue(reviewRequested: [], authored: []), rules: [rule]).muted
            .isEmpty)
    }

    // MARK: Filters tab and storage

    /// Settings › Filters edits the same rules, so the menu follows it.
    @Test func filtersTabChangesActLikeTheMenu() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.muteProject(atlas, for: .forever)
        let id = InboxRule.projectRuleID(action: .silence, projectID: "atlas")
        let rule = try #require(rules.rule(id: id))
        #expect(rule.action == .silence)
        #expect(rule.name == "Muted project: Atlas")
        #expect(rule.projectOnlyReferences == [atlas])

        rules.setEnabled(false, id: id)
        #expect(!rules.projectState.isMuted("atlas"))
        rules.setEnabled(true, id: id)
        #expect(rules.projectState.isMuted("atlas"))

        // A kind condition makes it a partial mute, not a project mute.
        var edited = rule
        edited.conditions.kinds = [.statusChanged]
        rules.update(edited)
        #expect(!rules.projectState.isMuted("atlas"))

        rules.delete(id: id)
        #expect(!rules.projectState.isMuted("atlas"))

        // A rule made in Settings hides the project like the menu's Hide.
        rules.add(InboxRule(
            id: "settings",
            name: "No Boreal",
            conditions: InboxRuleConditions(projects: [boreal])
        ))
        #expect(rules.projectState.hidden == [boreal])
        rules.unhideProject(id: "boreal")
        #expect(rules.rule(id: "settings") == nil)
    }

    @Test func projectRulesRoundTripThroughTheStore() throws {
        let defaults = try freshDefaults()
        let clock = TestClock(start)
        let first = InboxRules(store: InboxRuleStore(defaults: defaults), now: clock.read)
        first.claim(userID: "user-1")
        first.muteProject(atlas, for: .oneHour)
        first.hideProject(boreal)

        let saved = try #require(InboxRuleStore(defaults: defaults).load())
        #expect(saved.rules == first.rules)
        let relaunched = InboxRules(store: InboxRuleStore(defaults: defaults), now: clock.read)
        #expect(relaunched.rules == first.rules)
        #expect(relaunched.projectState == first.projectState)
        #expect(relaunched.projectState.muteEnd("atlas") == start.addingTimeInterval(3600))

        // A launch after the hour starts without the mute.
        clock.advance(by: 7200)
        let later = InboxRules(store: InboxRuleStore(defaults: defaults), now: clock.read)
        #expect(!later.projectState.isMuted("atlas"))
        #expect(later.projectState.isHidden("boreal"))
        #expect(InboxRuleStore(defaults: defaults).load()?.rules.count == 2)
    }

    @Test func rulesSavedBeforeExpiryExistedStillLoad() throws {
        let json = #"{"id":"old","name":"Old","isEnabled":true,"action":"mute","#
            + #""conditions":{"projects":[{"id":"atlas","name":"Atlas"}]}}"#
        let rule = try JSONDecoder().decode(InboxRule.self, from: Data(json.utf8))
        #expect(rule.expiresAt == nil)
        #expect(rule.projectOnlyReferences == [atlas])
        let silenced = InboxRule(
            name: "Quiet",
            action: .silence,
            conditions: InboxRuleConditions(projects: [atlas]),
            expiresAt: start
        )
        let decoded = try JSONDecoder().decode(InboxRule.self, from: JSONEncoder().encode(silenced))
        #expect(decoded == silenced)
    }

    @Test func workspaceSwitchKeepsEachAccountsProjects() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        rules.claim(userID: "user-1")
        rules.muteProject(atlas, for: .forever)
        rules.hideProject(boreal)

        rules.claim(userID: "user-2")
        #expect(rules.projectState == .empty)
        rules.hideProject(atlas)

        rules.claim(userID: "user-1")
        #expect(rules.projectState.isMuted("atlas"))
        #expect(!rules.projectState.isHidden("atlas"))
        #expect(rules.projectState.hidden == [boreal])

        rules.claim(userID: "user-2")
        #expect(!rules.projectState.isMuted("atlas"))
        #expect(rules.projectState.hidden == [atlas])
    }

    // MARK: Helpers

    private func rows() -> [InboxItem] {
        [
            item(id: "core-1", projectID: "core", projectName: "Core", minutesAgo: 1),
            item(id: "atlas-1", projectID: "atlas", projectName: "Atlas", minutesAgo: 2),
            item(id: "atlas-2", projectID: "atlas", projectName: "Atlas", minutesAgo: 3),
            item(id: "core-2", projectID: "core", projectName: "Core", minutesAgo: 4),
            item(id: "boreal-1", projectID: "boreal", projectName: "Boreal", minutesAgo: 5),
        ]
    }

    private func freshDefaults() throws -> UserDefaults {
        let suite = "ProjectRulesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}

/// A clock the tests move by hand.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date) {
        self.date = date
    }

    var read: @Sendable () -> Date {
        { [self] in lock.withLock { date } }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock { date = date.addingTimeInterval(seconds) }
    }
}

private actor ProjectFakeActions: InboxActionPerforming {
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
