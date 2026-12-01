import Foundation

/// What the sidebar footer shows about inbox sync.
public struct SyncStatus: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case syncing
        case rateLimited(retryAt: Date)
        case failed(message: String, retryAt: Date)
    }

    public var phase: Phase
    public var lastSyncedAt: Date?

    public init(phase: Phase = .idle, lastSyncedAt: Date? = nil) {
        self.phase = phase
        self.lastSyncedAt = lastSyncedAt
    }

    /// Footer text, for example "Synced 12s ago" or "Rate limited · retry in 2m".
    public func label(now: Date) -> String {
        switch phase {
        case let .rateLimited(retryAt):
            return "Rate limited · retry in \(Self.duration(retryAt.timeIntervalSince(now)))"
        case .failed:
            guard let lastSyncedAt else {
                return "Sync failed"
            }
            return "Sync failed · synced \(Self.ago(lastSyncedAt, now: now))"
        case .syncing where lastSyncedAt == nil:
            return "Syncing…"
        case .idle, .syncing:
            guard let lastSyncedAt else {
                return "Not synced yet"
            }
            return "Synced \(Self.ago(lastSyncedAt, now: now))"
        }
    }

    /// True when the footer should draw its warning dot.
    public var isDegraded: Bool {
        switch phase {
        case .rateLimited, .failed:
            true
        case .idle, .syncing:
            false
        }
    }

    static func ago(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 5 {
            return "just now"
        }
        return "\(duration(seconds)) ago"
    }

    /// Compact duration: 45s, 3m, 2h, 4d. Rounds down; never below 1s.
    static func duration(_ interval: TimeInterval) -> String {
        let seconds = max(Int(interval.rounded(.down)), 1)
        if seconds < 60 {
            return "\(seconds)s"
        }
        if seconds < 3600 {
            return "\(seconds / 60)m"
        }
        if seconds < 86400 {
            return "\(seconds / 3600)h"
        }
        return "\(seconds / 86400)d"
    }
}
