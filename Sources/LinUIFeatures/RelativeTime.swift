import Foundation

enum RelativeTime {
    enum Style {
        case compact
        case sentence
    }

    static func string(from date: Date, now: Date = .now, style: Style = .compact) -> String {
        let delta = now.timeIntervalSince(date)
        let minute: TimeInterval = 60
        let hour = minute * 60
        let day = hour * 24
        if delta < minute {
            return style == .compact ? "now" : "just now"
        }
        if delta < hour {
            return withAgo("\(Int(delta / minute))m", style: style)
        }
        if delta < day {
            return withAgo("\(Int(delta / hour))h", style: style)
        }
        if delta < day * 2 {
            return "Yesterday"
        }
        if delta < day * 7 {
            return formatted(date, pattern: "EEE")
        }
        return formatted(date, pattern: "MMM d")
    }

    private static func withAgo(_ value: String, style: Style) -> String {
        style == .sentence ? "\(value) ago" : value
    }

    private static func formatted(_ date: Date, pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
