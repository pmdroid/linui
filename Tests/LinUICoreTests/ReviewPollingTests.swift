import Foundation
@testable import LinUICore
import Testing

struct ReviewPollPlannerTests {
    private let now = reviewDate(0)

    @Test func successWaitsTheIntervalAndNothingPollsFasterThanAMinute() {
        var planner = ReviewPollPlanner()
        let next = planner.recordSuccess(
            at: now,
            result: ReviewFetchResult(reviewRequested: [], authored: [])
        )
        #expect(next == now.addingTimeInterval(120))
        #expect(ReviewPollConfiguration(interval: 5).interval == 60)
    }

    @Test func successWaitsForTheResetWhenTheBudgetCannotPayForAnotherPoll() {
        var planner = ReviewPollPlanner()
        let reset = now.addingTimeInterval(600)
        let spent = ReviewFetchResult(
            reviewRequested: [],
            authored: [],
            budget: GitHubRateBudget(resource: "search", limit: 30, remaining: 1, resetAt: reset),
            requestCount: 2
        )
        #expect(planner.recordSuccess(at: now, result: spent) == reset)
        #expect(planner.blockedUntil == reset)

        let plenty = ReviewFetchResult(
            reviewRequested: [],
            authored: [],
            budget: GitHubRateBudget(remaining: 28, resetAt: reset),
            requestCount: 2
        )
        #expect(planner.recordSuccess(at: now, result: plenty) == now.addingTimeInterval(120))
        #expect(planner.blockedUntil == nil)
    }

    @Test func rateLimitsBackOffExponentiallyAndHonourRetryAfterAndReset() {
        var planner = ReviewPollPlanner()
        #expect(planner.recordRateLimited(at: now, retryAfter: nil, budget: nil) == now
            .addingTimeInterval(60))
        #expect(planner.recordRateLimited(at: now, retryAfter: nil, budget: nil) == now
            .addingTimeInterval(120))
        #expect(planner.recordRateLimited(at: now, retryAfter: 900, budget: nil) == now
            .addingTimeInterval(900))
        let reset = now.addingTimeInterval(3000)
        let spent = GitHubRateBudget(remaining: 0, resetAt: reset)
        #expect(planner.recordRateLimited(at: now, retryAfter: 30, budget: spent) == reset)
        #expect(planner.consecutiveRateLimits == 4)

        for _ in 0 ..< 10 {
            _ = planner.recordRateLimited(at: now, retryAfter: nil, budget: nil)
        }
        #expect(planner.blockedUntil == now.addingTimeInterval(30 * 60))

        _ = planner.recordSuccess(at: now, result: ReviewFetchResult(reviewRequested: [], authored: []))
        #expect(planner.consecutiveRateLimits == 0)
    }

    @Test func failuresAndRefreshesRespectAnEarlierBlock() {
        var planner = ReviewPollPlanner()
        let blocked = planner.recordRateLimited(at: now, retryAfter: 600, budget: nil)
        #expect(planner.recordFailure(at: now) == blocked)
        #expect(planner.earliestRefresh(now: now, lastRequestAt: now) == blocked)

        let fresh = ReviewPollPlanner()
        #expect(fresh.recordFailure(at: now) == now.addingTimeInterval(120))
        #expect(fresh.earliestRefresh(now: now, lastRequestAt: nil) == now)
        #expect(fresh.earliestRefresh(now: now, lastRequestAt: now) == now.addingTimeInterval(10))
    }
}

@MainActor
struct ReviewQueueSyncTests {
    @Test func pollBuildsTheQueueWithLinksAndSkipsTheLookupWhenNothingChanged() async {
        let fetcher = ScriptedReviewFetcher([
            .success(ReviewFetchResult(reviewRequested: [reviewPull(1, updated: 10)], authored: [])),
            .success(ReviewFetchResult(
                reviewRequested: [reviewPull(1, updated: 10)],
                authored: [],
                changed: false
            )),
        ])
        let linker = RecordingLinker(links: [
            PullRequestLink(
                key: reviewKey(1),
                issue: LinkedIssue(id: "i1", identifier: "ARC-1", title: "T", projectName: "Atlas Sync")
            ),
        ])
        let sync = ReviewQueueSync(fetcher: fetcher, linker: linker, seenStore: nil, now: { reviewDate(0) })

        let next = await sync.poll()
        #expect(next == reviewDate(2))
        #expect(sync.status == .upToDate(reviewDate(0)))
        #expect(sync.queue.reviewRequested.first?.primaryIssue?.identifier == "ARC-1")
        #expect(sync.queue.unreadCount == 1)

        await sync.poll()
        #expect(await linker.calls == [[reviewKey(1)]])
        #expect(sync.queue.reviewRequested.first?.primaryIssue?.identifier == "ARC-1")
    }

    @Test func rateLimitSetsTheStatusAndPushesTheNextPollOut() async {
        let fetcher = ScriptedReviewFetcher([
            .failure(.rateLimited(retryAfter: 300, budget: nil)),
        ])
        let sync = ReviewQueueSync(fetcher: fetcher, linker: nil, seenStore: nil, now: { reviewDate(0) })
        let next = await sync.poll()
        #expect(next == reviewDate(5))
        #expect(sync.status == .rateLimited(until: reviewDate(5)))
        #expect(sync.nextPollAt == reviewDate(5))
    }

    @Test func notConnectedClearsTheQueue() async {
        let fetcher = ScriptedReviewFetcher([
            .success(ReviewFetchResult(reviewRequested: [reviewPull(1, updated: 10)], authored: [])),
            .failure(.notConnected),
        ])
        let sync = ReviewQueueSync(fetcher: fetcher, linker: nil, seenStore: nil, now: { reviewDate(0) })
        await sync.poll()
        #expect(!sync.queue.isEmpty)
        await sync.poll()
        #expect(sync.queue.isEmpty)
        #expect(sync.status == .notConnected)
    }

    @Test func openingARowMarksItSeenSavesAndReturnsLinearNotifications() async {
        let fetcher = ScriptedReviewFetcher([
            .success(ReviewFetchResult(reviewRequested: [reviewPull(1, updated: 10)], authored: [])),
        ])
        let linker = RecordingLinker(links: [
            PullRequestLink(key: reviewKey(1), issue: LinkedIssue(id: "i1", identifier: "ARC-1", title: "T")),
        ])
        let store = MemorySeenStore()
        let sync = ReviewQueueSync(
            fetcher: fetcher,
            linker: linker,
            seenStore: store,
            now: { reviewDate(20) }
        )
        await sync.poll()
        sync.updateNotifications([
            InboxItem(
                id: "n1",
                type: "issueReviewRequested",
                category: .issue,
                createdAt: reviewDate(5),
                actor: Person(id: "a", displayName: "A", avatarURL: nil),
                title: "T",
                issueID: "i1"
            ),
        ])
        let row = sync.queue.reviewRequested[0]
        #expect(row.unreadNotificationIDs == ["n1"])

        #expect(sync.markSeen(rowID: row.id) == ["n1"])
        #expect(store.saved?.seenAt(reviewKey(1)) == reviewDate(20))

        // Opened after the Linear notification arrived, so the row reads even
        // though Linear still has the notification unread.
        #expect(sync.queue.reviewRequested[0].isUnread == false)
        #expect(sync.queue.reviewRequested[0].unreadNotificationIDs == ["n1"])
        #expect(sync.markSeen(rowID: "missing").isEmpty)
    }

    @Test func aFailedLinkLookupKeepsTheRows() async {
        let fetcher = ScriptedReviewFetcher([
            .success(ReviewFetchResult(reviewRequested: [reviewPull(1, updated: 10)], authored: [])),
        ])
        let sync = ReviewQueueSync(
            fetcher: fetcher,
            linker: FailingLinker(),
            seenStore: nil,
            now: { reviewDate(0) }
        )
        await sync.poll()
        #expect(sync.queue.reviewRequested.count == 1)
        #expect(sync.queue.reviewRequested[0].linkedIssues.isEmpty)
    }

    @Test func runSleepsUntilEachPlannedPollAndStopsWhenCancelled() async {
        let fetcher = ScriptedReviewFetcher([
            .success(ReviewFetchResult(reviewRequested: [], authored: [])),
            .failure(.rateLimited(retryAfter: 600, budget: nil)),
        ])
        let sleeper = RecordingSleeper(limit: 3)
        let sync = ReviewQueueSync(
            fetcher: fetcher,
            linker: nil,
            seenStore: nil,
            now: { reviewDate(0) },
            sleep: { try await sleeper.sleep(until: $0) }
        )
        await sync.run()
        #expect(await sleeper.deadlines == [reviewDate(0), reviewDate(2), reviewDate(10)])
    }
}

private actor ScriptedReviewFetcher: ReviewFetching {
    private var script: [Result<ReviewFetchResult, ReviewFetchError>]

    init(_ script: [Result<ReviewFetchResult, ReviewFetchError>]) {
        self.script = script
    }

    func fetchReviews() async throws -> ReviewFetchResult {
        guard !script.isEmpty else {
            throw ReviewFetchError.http(status: 500, message: "Script ran out")
        }
        return try script.removeFirst().get()
    }
}

private actor RecordingLinker: PullRequestLinking {
    let found: [PullRequestLink]
    private(set) var calls: [[PullRequestKey]] = []

    init(links: [PullRequestLink]) {
        found = links
    }

    func links(for keys: [PullRequestKey]) async throws -> [PullRequestLink] {
        calls.append(keys)
        return found
    }
}

private struct FailingLinker: PullRequestLinking {
    func links(for _: [PullRequestKey]) async throws -> [PullRequestLink] {
        throw ReviewFetchError.http(status: 500, message: "down")
    }
}

private final class MemorySeenStore: ReviewSeenStore, @unchecked Sendable {
    var saved: ReviewSeenMarks?

    func load() -> ReviewSeenMarks {
        saved ?? ReviewSeenMarks()
    }

    func save(_ marks: ReviewSeenMarks) {
        saved = marks
    }
}

/// Records each deadline and throws `CancellationError` after `limit` sleeps.
private actor RecordingSleeper {
    private let limit: Int
    private(set) var deadlines: [Date] = []

    init(limit: Int) {
        self.limit = limit
    }

    func sleep(until deadline: Date) throws {
        deadlines.append(deadline)
        if deadlines.count >= limit {
            throw CancellationError()
        }
    }
}
