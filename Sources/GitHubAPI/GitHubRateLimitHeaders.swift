import Foundation
import LinUICore

/// Reads GitHub's rate-limit signals from a response.
///
/// Primary limits come as `x-ratelimit-*` headers, with `x-ratelimit-reset`
/// in UTC epoch seconds. A primary limit that is hit answers 403 or 429 with
/// `x-ratelimit-remaining: 0`. A secondary limit answers 403 or 429, often
/// with `retry-after` in seconds and a message that mentions the rate limit.
public enum GitHubRateLimitHeaders {
    /// Budget from response headers, matched case-insensitively. Nil when
    /// none of the headers are present.
    public static func budget(from headers: [String: String]) -> GitHubRateBudget? {
        let lowered = lowercased(headers)
        func int(_ name: String) -> Int? {
            lowered[name].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        let resetAt = int("x-ratelimit-reset").map { Date(timeIntervalSince1970: TimeInterval($0)) }
        let budget = GitHubRateBudget(
            resource: lowered["x-ratelimit-resource"],
            limit: int("x-ratelimit-limit"),
            remaining: int("x-ratelimit-remaining"),
            used: int("x-ratelimit-used"),
            resetAt: resetAt
        )
        return budget == GitHubRateBudget() ? nil : budget
    }

    /// Seconds from `retry-after`: delta-seconds or an HTTP date. Never negative.
    public static func retryAfter(from headers: [String: String], now: Date) -> TimeInterval? {
        guard let raw = lowercased(headers)["retry-after"]?.trimmingCharacters(in: .whitespaces) else {
            return nil
        }
        if let seconds = Double(raw), seconds.isFinite {
            return max(seconds, 0)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: raw) else {
            return nil
        }
        return max(date.timeIntervalSince(now), 0)
    }

    /// True when a 403 or 429 is a rate-limit answer rather than a
    /// permission error. Every 429 is one. A 403 is one when the budget is
    /// spent, `retry-after` is present, or the message says so.
    public static func isRateLimited(status: Int, headers: [String: String], message: String?) -> Bool {
        if status == 429 {
            return true
        }
        guard status == 403 else {
            return false
        }
        let lowered = lowercased(headers)
        if lowered["x-ratelimit-remaining"]?.trimmingCharacters(in: .whitespaces) == "0" {
            return true
        }
        if lowered["retry-after"] != nil {
            return true
        }
        return message?.lowercased().contains("rate limit") == true
    }

    private static func lowercased(_ headers: [String: String]) -> [String: String] {
        Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }
}
