import Foundation
import LinUICore

/// What an agent run is for: the Agent sessions panel's row title and the
/// target Retry and steering notes go to.
public struct AgentJob: Equatable, Hashable, Sendable, Codable {
    public enum Kind: String, Equatable, Hashable, Sendable, Codable {
        case triage
        case guide
        case suggestion
    }

    public var kind: Kind
    /// The pull request a Guide or suggestion is about.
    public var pullRequest: PullRequestKey?
    /// How many notifications a triage run was given.
    public var notificationCount: Int?

    public init(kind: Kind, pullRequest: PullRequestKey? = nil, notificationCount: Int? = nil) {
        self.kind = kind
        self.pullRequest = pullRequest
        self.notificationCount = notificationCount
    }

    public static func guide(_ pullRequest: PullRequestKey) -> AgentJob {
        AgentJob(kind: .guide, pullRequest: pullRequest)
    }

    public static func suggestion(_ pullRequest: PullRequestKey) -> AgentJob {
        AgentJob(kind: .suggestion, pullRequest: pullRequest)
    }

    public static func triage(notifications count: Int) -> AgentJob {
        AgentJob(kind: .triage, notificationCount: count)
    }

    /// "Guide · atlas-sync#1287", "Suggestion · atlas-sync#1287",
    /// "Triage · 8 notifications".
    public var title: String {
        switch kind {
        case .triage:
            guard let count = notificationCount else {
                return "Triage"
            }
            return "Triage · \(count) \(count == 1 ? "notification" : "notifications")"
        case .guide:
            return "Guide · " + (pullRequest.map(Self.shortName) ?? "pull request")
        case .suggestion:
            return "Suggestion · " + (pullRequest.map(Self.shortName) ?? "pull request")
        }
    }

    /// The pull request on GitHub, for Open PR.
    public var url: URL? {
        pullRequest?.url
    }

    /// Who handles Retry and steering for this job: one per kind and pull
    /// request (all triage runs share one).
    public var target: Target {
        Target(kind: kind, pullRequest: pullRequest)
    }

    public struct Target: Hashable, Sendable {
        public var kind: Kind
        public var pullRequest: PullRequestKey?

        public init(kind: Kind, pullRequest: PullRequestKey? = nil) {
            self.kind = kind
            self.pullRequest = pullRequest
        }
    }

    private static func shortName(_ key: PullRequestKey) -> String {
        "\(key.repo)#\(key.number)"
    }
}

public enum AgentRunStatus: Equatable, Sendable, Codable {
    case running
    case done
    case failed(String)
    case cancelled

    public var isRunning: Bool {
        self == .running
    }

    /// "Running", "Done", "Failed", "Stopped".
    public var label: String {
        switch self {
        case .running: "Running"
        case .done: "Done"
        case .failed: "Failed"
        case .cancelled: "Stopped"
        }
    }
}

/// One agent run: a triage pass, a Guide or a review suggestion, with every
/// prompt it took (corrections and parts included) in one transcript.
public struct AgentRun: Equatable, Sendable, Codable, Identifiable {
    public var id: UUID
    public var job: AgentJob
    public var backend: AgentBackendKind
    public var status: AgentRunStatus
    public var startedAt: Date
    public var endedAt: Date?
    public var transcript: AgentTranscript

    public init(
        id: UUID = UUID(),
        job: AgentJob,
        backend: AgentBackendKind,
        status: AgentRunStatus = .running,
        startedAt: Date,
        endedAt: Date? = nil,
        transcript: AgentTranscript = AgentTranscript()
    ) {
        self.id = id
        self.job = job
        self.backend = backend
        self.status = status
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.transcript = transcript
    }

    public var title: String {
        job.title
    }

    /// How long it ran, or has been running at `now`.
    public func duration(now: Date) -> TimeInterval {
        max(0, (endedAt ?? now).timeIntervalSince(startedAt))
    }

    /// "24s", "3m 05s", "1h 02m".
    public static func durationLabel(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        if total < 60 {
            return "\(total)s"
        }
        if total < 3600 {
            return "\(total / 60)m " + String(format: "%02ds", total % 60)
        }
        return "\(total / 3600)h " + String(format: "%02dm", total % 3600 / 60)
    }

    /// Unknown backends from a newer build read as the default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        job = try container.decode(AgentJob.self, forKey: .job)
        let rawBackend = try container.decodeIfPresent(String.self, forKey: .backend)
        backend = rawBackend.flatMap(AgentBackendKind.init(rawValue:)) ?? .default
        status = try container.decode(AgentRunStatus.self, forKey: .status)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        transcript = try container
            .decodeIfPresent(AgentTranscript.self, forKey: .transcript) ?? AgentTranscript()
    }
}

public extension GuideResult {
    /// How a Guide generation ends in the Agent sessions panel.
    var runStatus: AgentRunStatus {
        switch self {
        case .ready:
            .done
        case let .agentOff(reason):
            .failed(reason.message)
        case .failed(.agent(.cancelled)):
            .cancelled
        case let .failed(failure):
            .failed(failure.message)
        }
    }
}

public extension ReviewSuggestionResult {
    /// How a review suggestion ends in the Agent sessions panel.
    var runStatus: AgentRunStatus {
        switch self {
        case .ready:
            .done
        case let .agentOff(reason):
            .failed(reason.message)
        case .failed(.agent(.cancelled)):
            .cancelled
        case let .failed(failure):
            .failed(failure.message)
        }
    }
}
