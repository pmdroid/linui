import Foundation

/// The snooze choices in the toolbar, context menu, and Notification menu.
/// A custom time comes from a date picker and goes through `SnoozePreset.validCustomDate`.
public enum SnoozePreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case oneHour
    case tomorrow
    case nextWeek

    /// Snoozed rows come back at this local hour on preset days.
    public static let morningHour = 9

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .oneHour:
            "1 hour"
        case .tomorrow:
            "Tomorrow"
        case .nextWeek:
            "Next week"
        }
    }

    /// When the snooze ends.
    ///
    /// - 1 hour: exactly one hour from `now`.
    /// - Tomorrow: 9:00 on the next calendar day.
    /// - Next week: 9:00 on the first Monday after today, so on a Monday it is the one a week later.
    public func date(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .oneHour:
            return now.addingTimeInterval(60 * 60)
        case .tomorrow:
            return Self.morning(daysAfter: 1, from: now, calendar: calendar)
        case .nextWeek:
            let today = calendar.startOfDay(for: now)
            let weekday = calendar.component(.weekday, from: today)
            // Gregorian weekday numbers: Sunday is 1, Monday is 2.
            let monday = 2
            var days = (monday - weekday + 7) % 7
            if days == 0 {
                days = 7
            }
            return Self.morning(daysAfter: days, from: now, calendar: calendar)
        }
    }

    /// A default for the custom picker: tomorrow morning.
    public static func defaultCustomDate(from now: Date, calendar: Calendar = .current) -> Date {
        SnoozePreset.tomorrow.date(from: now, calendar: calendar)
    }

    /// A custom snooze must end in the future. Returns `nil` when it does not.
    public static func validCustomDate(_ date: Date, now: Date) -> Date? {
        date > now ? date : nil
    }

    private static func morning(daysAfter days: Int, from now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        let day = calendar.date(byAdding: .day, value: days, to: today) ?? today.addingTimeInterval(
            TimeInterval(days * 86400)
        )
        return calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: day) ?? day
    }
}
