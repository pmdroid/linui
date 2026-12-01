import Foundation

/// When to ask iOS for the next background app refresh (`BGAppRefreshTask`).
///
/// iOS decides when a refresh actually runs, usually not more than a few times
/// an hour and later for apps the user rarely opens. LinUI asks for the
/// inactive poll interval, but never sooner than `minimumInterval` and never
/// inside a rate-limit backoff.
public enum BackgroundRefreshPolicy {
    /// Registered in the iOS app's Info.plist under
    /// `BGTaskSchedulerPermittedIdentifiers`.
    public static let taskIdentifier = "com.pmdroid.linui.inbox-refresh"

    /// Asking for less than 15 minutes gains nothing: iOS throttles app
    /// refresh to about that.
    public static let minimumInterval: TimeInterval = 15 * 60

    /// - Parameters:
    ///   - configuration: the poll intervals from Settings. The inactive
    ///     interval is the regular gap.
    ///   - blockedUntil: the end of a rate-limit backoff, if one is running.
    public static func earliestBeginDate(
        now: Date,
        configuration: PollConfiguration,
        blockedUntil: Date? = nil
    ) -> Date {
        let gap = max(configuration.inactiveInterval, minimumInterval)
        let regular = now.addingTimeInterval(gap)
        guard let blockedUntil else {
            return regular
        }
        return max(regular, blockedUntil)
    }
}
