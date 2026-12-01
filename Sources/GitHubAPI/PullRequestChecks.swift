import Foundation

/// The CI checks on a pull request's head commit, for the summary bar's
/// "Checks 14/14". From `GET /repos/{owner}/{repo}/commits/{sha}/check-runs`,
/// which lists the latest run of each check. Only the first 100 runs count.
///
/// Reading check runs needs the GitHub App's Checks (read) permission. The
/// pane loads without them, so a missing permission only hides the badge.
public struct PullRequestChecks: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case passing
        case pending
        case failing
    }

    /// One check run: GitHub's `status` and, once `completed`, `conclusion`.
    public struct Run: Equatable, Sendable, Decodable {
        public var status: String
        public var conclusion: String?

        public init(status: String, conclusion: String? = nil) {
            self.status = status
            self.conclusion = conclusion
        }

        /// Conclusions GitHub shows as a failed check.
        static let failedConclusions: Set<String> = [
            "failure", "cancelled", "timed_out", "action_required", "startup_failure",
        ]

        var isCompleted: Bool {
            status.lowercased() == "completed"
        }

        var isFailed: Bool {
            isCompleted && Self.failedConclusions.contains(conclusion?.lowercased() ?? "")
        }
    }

    public var total: Int
    /// Completed without failing: success, neutral, skipped.
    public var passed: Int
    public var failed: Int

    public init(total: Int, passed: Int, failed: Int) {
        self.total = total
        self.passed = passed
        self.failed = failed
    }

    /// Nil when the commit has no check runs.
    public init?(runs: [Run]) {
        guard !runs.isEmpty else {
            return nil
        }
        let failed = runs.count(where: \.isFailed)
        let completed = runs.count(where: \.isCompleted)
        self.init(total: runs.count, passed: completed - failed, failed: failed)
    }

    /// Queued or running.
    public var pending: Int {
        max(total - passed - failed, 0)
    }

    public var state: State {
        if failed > 0 {
            return .failing
        }
        return pending > 0 ? .pending : .passing
    }

    /// "Checks 14/14", "Checks 12/14 · 2 failing" or "Checks 3/14 · 11 running".
    public var label: String {
        let base = "Checks \(passed)/\(total)"
        switch state {
        case .passing:
            return base
        case .failing:
            return "\(base) · \(failed) failing"
        case .pending:
            return "\(base) · \(pending) running"
        }
    }
}

/// Reads `GET /repos/{owner}/{repo}/commits/{sha}/check-runs`.
enum PullRequestChecksDecoder {
    private struct Response: Decodable {
        var checkRuns: [PullRequestChecks.Run]

        enum CodingKeys: String, CodingKey {
            case checkRuns = "check_runs"
        }
    }

    static func decode(_ data: Data) throws -> PullRequestChecks? {
        try PullRequestChecks(runs: JSONDecoder().decode(Response.self, from: data).checkRuns)
    }
}
