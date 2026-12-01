import Foundation

/// UserDefaults keys and labels for the poll interval settings.
public enum PollSettings {
    /// Seconds between polls while the app is active (Double).
    public static let activeIntervalKey = "poll.activeIntervalSeconds"
    /// Seconds between polls while the app is inactive (Double).
    public static let inactiveIntervalKey = "poll.inactiveIntervalSeconds"

    /// "30 seconds", "1 minute", "5 minutes".
    public static func label(for seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded())
        if whole < 60 || whole % 60 != 0 {
            return whole == 1 ? "1 second" : "\(whole) seconds"
        }
        let minutes = whole / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    /// Settings footer, for example "About 60 requests an hour while active.
    /// Linear allows 5,000."
    public static func budgetNote(activeSeconds: TimeInterval) -> String {
        let interval = max(activeSeconds, PollConfiguration.shortestInterval)
        let perHour = Int((3600 / interval).rounded())
        return "About \(perHour) requests an hour while active. Linear allows 5,000."
    }
}
