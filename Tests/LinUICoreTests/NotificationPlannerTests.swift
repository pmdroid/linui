import Foundation
@testable import LinUICore
import Testing

struct NotificationPlannerTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func firstPollRecordsTheInboxWithoutAlerting() {
        let items = [row("a", minutes: 0), row("b", minutes: 5)]
        let plan = plan(items, ledger: .empty)
        #expect(plan.alerts.isEmpty)
        #expect(plan.ledger.watermark == at(5))
        #expect(Set(plan.ledger.seen.keys) == ["a", "b"])
    }

    @Test func newUnreadRowAlertsOnceAcrossPolls() {
        let baseline = plan([row("a", minutes: 0)], ledger: .empty).ledger
        let second = plan([row("a", minutes: 0), row("b", minutes: 3)], ledger: baseline)
        #expect(second.alerts.map(\.id) == ["b"])

        let third = plan([row("a", minutes: 0), row("b", minutes: 3)], ledger: second.ledger)
        #expect(third.alerts.isEmpty)
    }

    @Test func ledgerSurvivesARelaunch() throws {
        let suite = "linui.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let firstLaunch = NotificationStateStore(defaults: defaults)
        let baseline = plan([row("a", minutes: 0)], ledger: firstLaunch.loadLedger())
        firstLaunch.saveLedger(baseline.ledger)
        let alerted = plan([row("a", minutes: 0), row("b", minutes: 1)], ledger: firstLaunch.loadLedger())
        #expect(alerted.alerts.map(\.id) == ["b"])
        firstLaunch.saveLedger(alerted.ledger)

        let relaunch = NotificationStateStore(defaults: defaults)
        let afterRelaunch = plan([row("a", minutes: 0), row("b", minutes: 1)], ledger: relaunch.loadLedger())
        #expect(afterRelaunch.alerts.isEmpty)
        #expect(relaunch.loadLedger() == alerted.ledger)
    }

    @Test func oldRowsScrollingIntoThePageDoNotAlert() {
        let baseline = plan([row("new", minutes: 120)], ledger: .empty).ledger
        // Archiving rows pulls an older, never-seen row into the first page.
        let later = plan([row("new", minutes: 120), row("old", minutes: 0)], ledger: baseline)
        #expect(later.alerts.isEmpty)
        #expect(later.ledger.seen["old"] == nil)
    }

    @Test func rowsSlightlyOutOfOrderStillAlert() {
        let baseline = plan([row("a", minutes: 60)], ledger: .empty).ledger
        let later = plan([row("a", minutes: 60), row("late", minutes: 55)], ledger: baseline)
        #expect(later.alerts.map(\.id) == ["late"])
    }

    @Test func readAndSnoozedRowsAreRecordedButNotAlerted() {
        let baseline = plan([row("a", minutes: 0)], ledger: .empty).ledger
        let read = row("read", minutes: 1, readAt: at(2))
        let snoozed = row("snoozed", minutes: 1, snoozedUntil: at(600))
        let plan = plan([row("a", minutes: 0), read, snoozed], ledger: baseline)
        #expect(plan.alerts.isEmpty)
        #expect(plan.ledger.seen["read"] != nil)
        #expect(plan.ledger.seen["snoozed"] != nil)
    }

    @Test func switchedOffCategoriesDoNotAlertAndDoNotReplayWhenSwitchedOn() {
        let baseline = plan([row("a", minutes: 0)], ledger: .empty).ledger
        var preferences = NotificationPreferences.standard
        preferences.setCategory(.comments, enabled: false)
        let items = [
            row("a", minutes: 0),
            row("comment", minutes: 1, type: "issueComment"),
            row("mention", minutes: 2, type: "issueMention"),
        ]
        let muted = plan(items, ledger: baseline, preferences: preferences)
        #expect(muted.alerts.map(\.id) == ["mention"])

        let reenabled = plan(items, ledger: muted.ledger, preferences: .standard)
        #expect(reenabled.alerts.isEmpty)
    }

    @Test func mainSwitchSilencesEveryCategory() {
        let baseline = plan([row("a", minutes: 0)], ledger: .empty).ledger
        let off = NotificationPreferences(isEnabled: false, disabledCategories: [])
        let plan = plan([row("a", minutes: 0), row("b", minutes: 1)], ledger: baseline, preferences: off)
        #expect(plan.alerts.isEmpty)
        #expect(plan.ledger.seen["b"] != nil)
    }

    @Test func burstIsCappedToTheNewestRows() {
        let baseline = plan([row("a", minutes: 0)], ledger: .empty).ledger
        let burst = (1 ... 8).map { row("n\($0)", minutes: Double($0)) }
        let plan = plan([row("a", minutes: 0)] + burst, ledger: baseline)
        #expect(plan.alerts.map(\.id) == ["n4", "n5", "n6", "n7", "n8"])
        #expect(plan.overflowCount == 3)
        #expect(plan.ledger.alerted.keys.sorted() == ["n4", "n5", "n6", "n7", "n8"])
    }

    @Test func alertedRowReadElsewhereIsWithdrawnOnce() {
        let baseline = plan([row("a", minutes: 0)], ledger: .empty).ledger
        let alerted = plan([row("a", minutes: 0), row("b", minutes: 1)], ledger: baseline)
        #expect(alerted.alerts.map(\.id) == ["b"])

        let read = plan([row("a", minutes: 0), row("b", minutes: 1, readAt: at(3))], ledger: alerted.ledger)
        #expect(read.withdrawnIDs == ["b"])
        #expect(read.ledger.alerted["b"] == nil)

        let again = plan([row("a", minutes: 0), row("b", minutes: 1, readAt: at(3))], ledger: read.ledger)
        #expect(again.withdrawnIDs.isEmpty)
    }

    @Test func seenIDsArePrunedBelowTheAlertFloor() {
        let baseline = plan([row("a", minutes: 0)], ledger: .empty).ledger
        let later = plan([row("a", minutes: 0), row("b", minutes: 600)], ledger: baseline)
        #expect(later.ledger.seen.keys.sorted() == ["b"])
        // "a" is gone from the ledger but sits below the watermark, so it stays quiet.
        let again = plan([row("a", minutes: 0), row("b", minutes: 600)], ledger: later.ledger)
        #expect(again.alerts.isEmpty)
    }

    // MARK: - Helpers

    private func at(_ minutes: Double) -> Date {
        start.addingTimeInterval(minutes * 60)
    }

    private func plan(
        _ items: [InboxItem],
        ledger: NotificationLedger,
        preferences: NotificationPreferences = .standard
    ) -> NotificationPlan {
        let newest = items.map(\.createdAt).max() ?? start
        return NotificationPlanner.plan(
            items: items,
            ledger: ledger,
            preferences: preferences,
            now: newest.addingTimeInterval(60)
        )
    }

    private func row(
        _ id: String,
        minutes: Double,
        type: String = "issueMention",
        readAt: Date? = nil,
        snoozedUntil: Date? = nil
    ) -> InboxItem {
        InboxItem(
            id: id,
            type: type,
            category: .issue,
            readAt: readAt,
            snoozedUntilAt: snoozedUntil,
            createdAt: at(minutes),
            actor: Person(id: "u", displayName: "Maya Chen", avatarURL: nil),
            title: "Title \(id)"
        )
    }
}
