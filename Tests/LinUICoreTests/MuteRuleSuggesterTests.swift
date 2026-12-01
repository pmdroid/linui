import Foundation
@testable import LinUICore
import Testing

/// "Learn from my actions": repeated archives offer a mute rule, and only an
/// explicit accept adds one.
@MainActor
struct MuteRuleSuggesterTests {
    private let atlas = InboxRuleReference(id: "atlas", name: "Atlas Sync")

    @Test func archivingSeveralMatchingRowsOffersARule() throws {
        let harness = try Harness()
        harness.archive("s1")
        harness.archive("s2")
        #expect(harness.suggestions.offer == nil)

        harness.archive("s3")
        let offer = try #require(harness.suggestions.offer)
        #expect(offer.pattern == MuteRulePattern(kind: .statusChanged, scope: .project, reference: atlas))
        #expect(offer.origin == .repeated(count: 3, actions: [.archived]))
        #expect(offer.title == "Hide these from now on?")
        #expect(offer.message.hasPrefix("You archived 3 status changes in Atlas Sync."))
        // Offering is all it did.
        #expect(harness.rules.rules == InboxRule.defaults)
    }

    @Test func acceptingCreatesAMuteRuleTheMutedViewHonors() throws {
        let harness = try Harness()
        for id in ["s1", "s2", "s3"] {
            harness.archive(id)
        }
        let offer = try #require(harness.suggestions.offer)

        let rule = try #require(harness.suggestions.accept(offer))
        #expect(rule.action == .mute)
        #expect(rule.isEnabled)
        #expect(rule.name == "Status changes in Atlas Sync")
        #expect(rule.conditions == InboxRuleConditions(kinds: [.statusChanged], projects: [atlas]))
        #expect(harness.rules.rules.map(\.id) == InboxRule.defaults.map(\.id) + [rule.id])
        #expect(harness.suggestions.offer == nil)

        // AppInbox hands every rules change to the controller.
        harness.controller.setRules(harness.rules.rules, exceptions: harness.rules.exceptions)
        let muted = MutedInbox(
            notifications: harness.controller.items,
            notificationRules: harness.controller.ruleOutcome.muted,
            rules: harness.rules.rules
        )
        #expect(Set(muted.entries.map(\.id)) == ["s4"])
        #expect(muted.groups.map(\.ruleID) == [rule.id])
        #expect(harness.controller.outline.muted.items.map(\.id) == ["s4"])
        #expect(!harness.controller.visibleItems.contains { $0.id == "s4" })
        // Other kinds in the project and status changes elsewhere stay.
        #expect(harness.controller.visibleItems.map(\.id).sorted() == ["c1", "s-other"])
    }

    @Test func decliningDoesNotChangeFilters() throws {
        let harness = try Harness()
        let savedRules = harness.defaults.data(forKey: InboxRuleStore.key)
        for id in ["s1", "s2", "s3"] {
            harness.archive(id)
        }
        let offer = try #require(harness.suggestions.offer)

        harness.suggestions.decline(offer)
        #expect(harness.suggestions.offer == nil)
        #expect(harness.rules.rules == InboxRule.defaults)
        #expect(harness.rules.shownAnyway.isEmpty)
        #expect(harness.defaults.data(forKey: InboxRuleStore.key) == savedRules)
        #expect(harness.controller.outline.muted.items.isEmpty)

        // The same pattern isn't offered again.
        harness.archive("s4")
        #expect(harness.suggestions.offer == nil)
        #expect(harness.rules.rules == InboxRule.defaults)
    }

    @Test func noStandingRuleIsCreatedWithoutAnExplicitConfirm() throws {
        let harness = try Harness()
        for id in ["s1", "s2", "s3", "s4", "c1", "s-other"] {
            harness.archive(id)
        }
        #expect(harness.suggestions.offer != nil)
        _ = harness.suggestions.propose(for: harness.row("c1"))
        harness.suggestions.record([harness.row("c1")], as: .ignored)
        harness.suggestions.forget(itemIDs: ["s1"])
        #expect(harness.rules.rules == InboxRule.defaults)
        #expect(harness.defaults.data(forKey: InboxRuleStore.key) == nil)

        // accept() without an offer does nothing either.
        let empty = try Harness()
        #expect(empty.suggestions.accept() == nil)
        #expect(empty.rules.rules == InboxRule.defaults)
    }

    @Test func rowsAboutOneIssueCountOnce() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        let suggestions = MuteRuleSuggester(rules: rules)
        let rows = (1 ... 3).map { index in
            var row = item(
                id: "r\(index)",
                type: "issueStatusChanged",
                projectID: "atlas",
                projectName: "Atlas Sync"
            )
            row.issueID = "issue-1"
            return row
        }
        suggestions.record(rows, as: .archived)
        #expect(suggestions.offer == nil)
    }

    @Test func undoingAnArchiveWithdrawsTheOffer() async throws {
        let harness = try Harness()
        harness.archive("s1")
        harness.archive("s2")
        let last = harness.controller.archive(id: "s3")
        #expect(harness.suggestions.offer != nil)
        await last?.value

        await harness.controller.undoArchive()?.value
        #expect(harness.suggestions.offer == nil)
        #expect(!harness.suggestions.signals.contains { $0.itemID == "s3" })
    }

    @Test func ruleArchivesAreNotLearnedFrom() throws {
        let archiveRule = InboxRule(
            name: "Archive status",
            action: .archive,
            conditions: InboxRuleConditions(kinds: [.statusChanged])
        )
        let harness = try Harness(rules: [archiveRule])
        harness.controller.applyPoll(harness.rows)
        #expect(!harness.controller.items.contains { $0.kind == .statusChanged })
        #expect(harness.suggestions.signals.isEmpty)
        #expect(harness.suggestions.offer == nil)
    }

    @Test func anExistingEnabledRuleSuppressesTheOffer() throws {
        let harness = try Harness()
        harness.rules.add(InboxRule(
            name: "Mine",
            isEnabled: true,
            conditions: InboxRuleConditions(kinds: [.statusChanged], projects: [atlas])
        ))
        // Rows already archived before the rule existed.
        harness.suggestions.record(["s1", "s2", "s3"].map(harness.row), as: .archived)
        #expect(harness.suggestions.offer?.pattern.scope == .actor)
    }

    @Test func agentProposalOffersWithoutAddingARule() throws {
        let harness = try Harness()
        let offer = try #require(harness.suggestions.propose(for: harness.row("c1")))
        #expect(offer.origin == .agent(itemTitle: "Title c1"))
        #expect(offer.pattern.scope == .project)
        #expect(harness.suggestions.offer == offer)
        #expect(harness.rules.rules == InboxRule.defaults)
    }

    @Test func whatWasLearnedIsSavedPerUser() throws {
        let defaults = try freshDefaults()
        let rules = InboxRules(store: InboxRuleStore(defaults: defaults))
        let store = MuteRuleSuggestionStore(defaults: defaults)
        let first = MuteRuleSuggester(rules: rules, store: store)
        first.claim(userID: "me")
        first.record([item(id: "a", type: "issueStatusChanged", projectID: "atlas")], as: .archived)

        let relaunched = MuteRuleSuggester(rules: rules, store: store)
        #expect(relaunched.signals.map(\.itemID) == ["a"])
        relaunched.claim(userID: "me")
        #expect(relaunched.signals.count == 1)
        relaunched.claim(userID: "someone-else")
        #expect(relaunched.signals.isEmpty)
        #expect(MuteRuleSuggestionStore.key.hasPrefix(LocalAccountData.accountKeyPrefix))
        // Switching back to the first workspace's user brings its signals back.
        relaunched.claim(userID: "me")
        #expect(relaunched.signals.map(\.itemID) == ["a"])
    }

    @Test func oldSignalsExpire() throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        let clock = Clock(Date(timeIntervalSince1970: 1_700_000_000))
        let suggestions = MuteRuleSuggester(rules: rules, window: 60, now: { clock.now })
        suggestions.record([item(id: "a", type: "issueStatusChanged", projectID: "atlas")], as: .archived)
        clock.now = clock.now.addingTimeInterval(120)
        suggestions.record([item(id: "b", type: "issueStatusChanged", projectID: "atlas")], as: .archived)
        #expect(suggestions.signals.map(\.itemID) == ["b"])
    }
}

private final class Clock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) {
        self.now = now
    }
}

private func freshDefaults() throws -> UserDefaults {
    let suite = "MuteRuleSuggesterTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

/// An inbox with four status changes and a comment in Atlas Sync and one
/// status change elsewhere, wired the way `AppInbox` wires it.
@MainActor
private struct Harness {
    let defaults: UserDefaults
    let rules: InboxRules
    let suggestions: MuteRuleSuggester
    let controller: InboxController
    let rows: [InboxItem]

    init(rules extra: [InboxRule] = []) throws {
        defaults = try freshDefaults()
        rules = InboxRules(store: InboxRuleStore(defaults: defaults))
        for rule in extra {
            rules.add(rule)
        }
        suggestions = MuteRuleSuggester(rules: rules)
        rows = ["s1", "s2", "s3", "s4"].enumerated().map { index, id in
            item(
                id: id,
                type: "issueStatusChanged",
                projectID: "atlas",
                projectName: "Atlas Sync",
                minutesAgo: index
            )
        } + [
            item(
                id: "c1",
                type: "issueNewComment",
                projectID: "atlas",
                projectName: "Atlas Sync",
                minutesAgo: 5
            ),
            item(
                id: "s-other",
                type: "issueStatusChanged",
                projectID: "billing",
                projectName: "Billing",
                minutesAgo: 6
            ),
        ]
        controller = InboxController(
            items: rows,
            actions: SuggesterFakeActions(),
            rules: rules.rules,
            exceptions: rules.exceptions,
            undoWindow: .seconds(60)
        )
        let suggestions = suggestions
        controller.onUserArchive = { items in suggestions.record(items, as: .archived) }
        controller.onArchiveReverted = { ids in suggestions.forget(itemIDs: ids) }
    }

    func row(_ id: String) -> InboxItem {
        rows.first { $0.id == id }!
    }

    func archive(_ id: String) {
        _ = controller.archive(id: id)
    }
}

private actor SuggesterFakeActions: InboxActionPerforming {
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
