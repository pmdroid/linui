import Foundation
import LinUICore

/// A clock that only moves when a test advances it. `sleep(until:)` parks the
/// caller until `advance` passes the deadline.
final class ManualClock: PollClock, @unchecked Sendable {
    private struct Sleeper {
        var deadline: Date
        var continuation: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private var current: Date
    private var sleepers: [UUID: Sleeper] = [:]

    init(start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = start
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// Deadlines of every parked sleeper, earliest first.
    var pendingDeadlines: [Date] {
        lock.lock()
        defer { lock.unlock() }
        return sleepers.values.map(\.deadline).sorted()
    }

    func sleep(until deadline: Date) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<
                Void,
                any Error
            >) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                } else if deadline <= current {
                    lock.unlock()
                    continuation.resume()
                } else {
                    sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
                    lock.unlock()
                }
            }
        } onCancel: {
            lock.lock()
            let sleeper = sleepers.removeValue(forKey: id)
            lock.unlock()
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by seconds: TimeInterval) {
        advance(to: now.addingTimeInterval(seconds))
    }

    func advance(to date: Date) {
        lock.lock()
        current = max(current, date)
        let due = sleepers.filter { $0.value.deadline <= current }
        for key in due.keys {
            sleepers.removeValue(forKey: key)
        }
        lock.unlock()
        for sleeper in due.values {
            sleeper.continuation.resume()
        }
    }

    /// Waits (in real time, up to 2 s) until something is parked on the clock
    /// and returns the earliest deadline.
    func nextDeadline() async throws -> Date {
        for _ in 0 ..< 2000 {
            if let deadline = pendingDeadlines.first {
                return deadline
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        throw ManualClockTimeout()
    }

    /// Lets other tasks run, so a test can check that nothing happened.
    func settle() async throws {
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
}

struct ManualClockTimeout: Error {}

/// Answers each poll with the next scripted step, then repeats `fallback`.
actor ScriptedFetcher: InboxFetching {
    enum Step {
        case items([InboxItem], RateLimitSnapshot?)
        case rateLimited(RateLimitedError)
        case failure(String)
    }

    private var steps: [Step]
    private let fallback: Step
    private let clock: ManualClock
    private(set) var requestTimes: [Date] = []

    init(clock: ManualClock, steps: [Step] = [], fallback: Step = .items([], nil)) {
        self.clock = clock
        self.steps = steps
        self.fallback = fallback
    }

    var requestCount: Int {
        requestTimes.count
    }

    func fetchInbox() async throws -> InboxFetchResult {
        requestTimes.append(clock.now)
        let step = steps.isEmpty ? fallback : steps.removeFirst()
        switch step {
        case let .items(items, snapshot):
            return InboxFetchResult(items: items, rateLimit: snapshot)
        case let .rateLimited(error):
            throw error
        case let .failure(message):
            throw ScriptedFailure(message: message)
        }
    }
}

struct ScriptedFailure: Error, LocalizedError {
    var message: String

    var errorDescription: String? {
        message
    }
}

actor EventLog {
    private(set) var events: [PollEvent] = []

    func append(_ event: PollEvent) {
        events.append(event)
    }

    var syncs: [PollSync] {
        events.compactMap { event in
            if case let .synced(sync) = event {
                return sync
            }
            return nil
        }
    }

    var rateLimitedRetries: [Date] {
        events.compactMap { event in
            if case let .rateLimited(_, retryAt) = event {
                return retryAt
            }
            return nil
        }
    }
}

func pollItem(_ id: String, unread: Bool = true, minutesAgo: Double = 1) -> InboxItem {
    InboxItem(
        id: id,
        type: "issueComment",
        category: .issue,
        readAt: unread ? nil : Date(timeIntervalSince1970: 1_799_999_000),
        createdAt: Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60),
        actor: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil),
        title: "Row \(id)",
        message: NotificationMessage(comment: MessageBody(body: "Body \(id)"))
    )
}
