import Foundation
import OSLog

/// LinUI's `os_log` subsystem, and the recent lines debug exports include.
enum DebugLog {
    static let subsystem = "com.pmdroid.linui"
    private static let inbox = Logger(subsystem: subsystem, category: "inbox")
    private static let export = Logger(subsystem: subsystem, category: "debug-export")

    private static let review = Logger(subsystem: subsystem, category: "pr-review")

    static func diffVisible(_ duration: Duration) {
        review.notice("diff visible (first paint) after \(String(describing: duration), privacy: .public)")
    }

    static func askCodexFinished(seconds: TimeInterval) {
        review.notice("Ask Codex finished after \(seconds, privacy: .public) s")
    }

    /// A failed poll. The message is an error description, never a token.
    static func pollFailed(_ message: String) {
        inbox.error("Poll failed: \(message, privacy: .public)")
    }

    static func polled(rows: Int) {
        inbox.debug("Polled \(rows, privacy: .public) rows")
    }

    static func exporting(rows: Int, captureEnabled: Bool, responses: Int) {
        export.notice(
            "Exporting \(rows, privacy: .public) rows; capture \(captureEnabled ? "on" : "off", privacy: .public), \(responses, privacy: .public) responses"
        )
    }

    /// The newest lines this process logged under `subsystem`, oldest first.
    /// Reading the store is slow, so it runs off the main actor.
    static func recentLines(limit: Int = 500) async -> [String] {
        await Task.detached(priority: .utility) {
            do {
                let store = try OSLogStore(scope: .currentProcessIdentifier)
                let predicate = NSPredicate(format: "subsystem == %@", DebugLog.subsystem)
                var lines: [String] = []
                for case let entry as OSLogEntryLog in try store.getEntries(matching: predicate) {
                    lines.append(DebugLog.line(for: entry))
                }
                return Array(lines.suffix(limit))
            } catch {
                return ["Could not read the log: \(error.localizedDescription)"]
            }
        }.value
    }

    private static func line(for entry: OSLogEntryLog) -> String {
        let date = entry.date.formatted(.iso8601)
        return "\(date) [\(entry.category)] \(level(entry.level)) \(entry.composedMessage)"
    }

    private static func level(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        default: "log"
        }
    }
}
