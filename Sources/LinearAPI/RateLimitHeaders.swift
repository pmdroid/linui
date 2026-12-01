import Foundation
import LinUICore

/// Reads Linear's rate-limit headers.
///
/// Linear reports two hourly budgets per user: requests
/// (`X-RateLimit-Requests-Limit/-Remaining/-Reset`) and complexity points
/// (`X-RateLimit-Complexity-Limit/-Remaining/-Reset`). Reset values are UTC
/// epoch milliseconds. `X-Complexity` is the cost of the request itself.
public enum RateLimitHeaders {
    /// Builds a snapshot from response headers. Header names are matched
    /// case-insensitively. Returns nil when none of the headers are present.
    public static func snapshot(from headers: [String: String]) -> RateLimitSnapshot? {
        let lowered = Dictionary(
            headers.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        func int(_ name: String) -> Int? {
            lowered[name].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        func date(_ name: String) -> Date? {
            lowered[name].flatMap(epochDate)
        }
        let snapshot = RateLimitSnapshot(
            requestsLimit: int("x-ratelimit-requests-limit"),
            requestsRemaining: int("x-ratelimit-requests-remaining"),
            requestsResetAt: date("x-ratelimit-requests-reset"),
            complexityLimit: int("x-ratelimit-complexity-limit"),
            complexityRemaining: int("x-ratelimit-complexity-remaining"),
            complexityResetAt: date("x-ratelimit-complexity-reset"),
            queryComplexity: int("x-complexity")
        )
        return snapshot.isEmpty ? nil : snapshot
    }

    /// Seconds to wait from a `Retry-After` value: either delta-seconds or an
    /// HTTP date. Nil when the value is missing or unreadable. Never negative.
    public static func retryAfter(from headers: [String: String], now: Date) -> TimeInterval? {
        guard let raw = headers.first(where: { $0.key.lowercased() == "retry-after" })?.value else {
            return nil
        }
        let value = raw.trimmingCharacters(in: .whitespaces)
        if let seconds = Double(value), seconds.isFinite {
            return max(seconds, 0)
        }
        guard let date = httpDate(value) else {
            return nil
        }
        return max(date.timeIntervalSince(now), 0)
    }

    /// Reset headers are epoch milliseconds. Values too small to be
    /// milliseconds are read as seconds.
    static func epochDate(_ raw: String) -> Date? {
        guard let number = Double(raw.trimmingCharacters(in: .whitespaces)), number.isFinite, number > 0
        else {
            return nil
        }
        let seconds = number >= 100_000_000_000 ? number / 1000 : number
        return Date(timeIntervalSince1970: seconds)
    }

    static func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }
}
