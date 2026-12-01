import Foundation
import LinUICore
import Testing

struct PollPlannerTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func backoffDoublesAndStopsAtTheCeiling() {
        var planner = PollPlanner()
        let limited = RateLimitedError(retryAfter: nil, snapshot: nil)
        let waits = (0 ..< 8).map { _ in
            planner.recordRateLimited(at: now, error: limited).timeIntervalSince(now)
        }
        #expect(waits == [60, 120, 240, 480, 960, 1800, 1800, 1800])
        #expect(planner.consecutiveRateLimits == 8)

        _ = planner.recordSuccess(at: now, rateLimit: nil)
        #expect(planner.consecutiveRateLimits == 0)
        #expect(planner.blockedUntil == nil)
    }

    @Test func retryAfterLongerThanTheCeilingIsHonoured() {
        var planner = PollPlanner()
        let next = planner.recordRateLimited(
            at: now,
            error: RateLimitedError(retryAfter: 7200, snapshot: nil)
        )
        #expect(next == now.addingTimeInterval(7200))
        #expect(planner.earliestRefresh(now: now, lastRequestAt: now) == next)
        #expect(planner.recordFailure(at: now) == next)
    }

    @Test func exhaustedUntilUsesTheLatestSpentBudget() {
        let snapshot = RateLimitSnapshot(
            requestsRemaining: 0,
            requestsResetAt: now.addingTimeInterval(100),
            complexityRemaining: 0,
            complexityResetAt: now.addingTimeInterval(300)
        )
        #expect(snapshot.exhaustedUntil == now.addingTimeInterval(300))
        #expect(RateLimitSnapshot(requestsRemaining: 10, requestsResetAt: now).exhaustedUntil == nil)
        #expect(RateLimitSnapshot().isEmpty)
    }

    @Test func settingsValuesAreClamped() {
        let fast = PollConfiguration.fromSettings(activeSeconds: 1, inactiveSeconds: 1)
        #expect(fast.activeInterval == PollConfiguration.shortestInterval)
        #expect(fast.inactiveInterval == PollConfiguration.shortestInterval)

        let inverted = PollConfiguration.fromSettings(activeSeconds: 300, inactiveSeconds: 120)
        #expect(inverted.inactiveInterval == 300)

        #expect(PollConfiguration.activeIntervalChoices.contains(PollConfiguration.default.activeInterval))
        #expect(PollConfiguration.inactiveIntervalChoices
            .contains(PollConfiguration.default.inactiveInterval))
    }

    @Test func settingsLabels() {
        #expect(PollConfiguration.activeIntervalChoices.map(PollSettings.label(for:)) == [
            "30 seconds", "1 minute", "2 minutes", "5 minutes",
        ])
        #expect(PollSettings.label(for: 90) == "90 seconds")
        #expect(
            PollSettings.budgetNote(activeSeconds: 60)
                == "About 60 requests an hour while active. Linear allows 5,000."
        )
        #expect(PollSettings.budgetNote(activeSeconds: 1).hasPrefix("About 120 requests"))
    }

    @Test func defaultCadenceStaysWellUnderTheOAuthLimit() {
        let perHour = 3600 / PollConfiguration.default.activeInterval
        #expect(perHour == 60)
        let worstCase = 3600 / PollConfiguration.shortestInterval
        #expect(worstCase < 5000 / 10)
    }
}

struct InboxDiffTests {
    @Test func reportsInsertedUpdatedAndRemovedRows() {
        let kept = pollItem("kept")
        var changed = pollItem("changed")
        let gone = pollItem("gone")
        let added = pollItem("added", minutesAgo: 0)
        let previous = [kept, changed, gone]
        changed.readAt = Date(timeIntervalSince1970: 1_800_000_000)

        let diff = InboxDiff.between(previous: previous, current: [kept, changed, added])
        #expect(diff.inserted.map(\.id) == ["added"])
        #expect(diff.updated.map(\.id) == ["changed"])
        #expect(diff.removedIDs == ["gone"])
        #expect(diff.newUnread.map(\.id) == ["added"])
        #expect(!diff.isEmpty)
        #expect(InboxDiff.between(previous: previous, current: previous).isEmpty)
    }

    @Test func firstLoadIsNotNews() {
        let diff = InboxDiff.between(previous: nil, current: [pollItem("a")])
        #expect(diff.isInitialLoad)
        #expect(diff.inserted.map(\.id) == ["a"])
        #expect(diff.newUnread.isEmpty)
    }
}

struct SyncStatusTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func footerLabels() {
        #expect(SyncStatus().label(now: now) == "Not synced yet")
        #expect(SyncStatus(phase: .syncing).label(now: now) == "Syncing…")
        #expect(SyncStatus(lastSyncedAt: now.addingTimeInterval(-2)).label(now: now) == "Synced just now")
        #expect(SyncStatus(lastSyncedAt: now.addingTimeInterval(-42)).label(now: now) == "Synced 42s ago")
        #expect(
            SyncStatus(phase: .syncing, lastSyncedAt: now.addingTimeInterval(-61)).label(now: now)
                == "Synced 1m ago"
        )
        #expect(SyncStatus(lastSyncedAt: now.addingTimeInterval(-7300)).label(now: now) == "Synced 2h ago")
        #expect(SyncStatus(lastSyncedAt: now.addingTimeInterval(-200_000)).label(now: now) == "Synced 2d ago")
    }

    @Test func degradedLabels() {
        let limited = SyncStatus(phase: .rateLimited(retryAt: now.addingTimeInterval(150)))
        #expect(limited.label(now: now) == "Rate limited · retry in 2m")
        #expect(limited.isDegraded)

        let failed = SyncStatus(
            phase: .failed(message: "offline", retryAt: now),
            lastSyncedAt: now.addingTimeInterval(-90)
        )
        #expect(failed.label(now: now) == "Sync failed · synced 1m ago")
        #expect(SyncStatus(phase: .failed(message: "x", retryAt: now)).label(now: now) == "Sync failed")
        #expect(!SyncStatus().isDegraded)
    }
}
