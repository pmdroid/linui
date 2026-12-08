import Foundation

/// A Linear agent session: one agent (Paws, Cursor, Codex, …) working on an
/// issue it was delegated or mentioned on. Read from Linear's public
/// `agentSessions` / `agentSession` queries with the user's OAuth token.
///
/// Named `LinearAgentSession` so it doesn't clash with LinUIAgent's
/// `AgentSession` (a local Codex/ACP run).
public struct LinearAgentSession: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var status: LinearAgentSessionStatus
    /// The agent's app user, for example Paws.
    public var agent: Person
    /// The person the agent works for. Nil when an automation started the
    /// session with no responsible human.
    public var creator: Person?
    public var issue: LinearAgentSessionIssue?
    /// The comment the reply box answers: the top-level comment of the
    /// session's thread. Nil when the session has no thread yet.
    public var threadCommentID: String?
    /// The session in Linear's web app.
    public var url: URL?
    /// Links the agent attached, such as its pull request.
    public var externalLinks: [LinearAgentSessionLink]
    public var plan: [LinearAgentPlanStep]
    public var summary: String?
    public var latestActivity: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var startedAt: Date?
    public var endedAt: Date?
    public var dismissedAt: Date?

    public init(
        id: String,
        status: LinearAgentSessionStatus,
        agent: Person,
        creator: Person? = nil,
        issue: LinearAgentSessionIssue? = nil,
        threadCommentID: String? = nil,
        url: URL? = nil,
        externalLinks: [LinearAgentSessionLink] = [],
        plan: [LinearAgentPlanStep] = [],
        summary: String? = nil,
        latestActivity: String? = nil,
        createdAt: Date,
        updatedAt: Date,
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        dismissedAt: Date? = nil
    ) {
        self.id = id
        self.status = status
        self.agent = agent
        self.creator = creator
        self.issue = issue
        self.threadCommentID = threadCommentID
        self.url = url
        self.externalLinks = externalLinks
        self.plan = plan
        self.summary = summary
        self.latestActivity = latestActivity
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.dismissedAt = dismissedAt
    }

    /// Counted in the toolbar and menu bar, and shown as a chip on the issue:
    /// the agent is working or waiting for an answer. A dismissed session
    /// has stopped, whatever its last status says.
    public var isRunning: Bool {
        status.isRunning && dismissedAt == nil
    }

    /// "Paws · PAS-3084", or the agent's name alone without an issue.
    public var headline: String {
        guard let identifier = issue?.identifier else {
            return agent.displayName
        }
        return "\(agent.displayName) · \(identifier)"
    }

    /// The issue title, else the agent's summary.
    public var subtitle: String? {
        issue?.title ?? summary
    }

    /// Links to GitHub pull requests the agent attached.
    public var pullRequestLinks: [LinearAgentSessionLink] {
        externalLinks.filter(\.isPullRequest)
    }
}

/// `AgentSessionStatus` in Linear's schema.
public enum LinearAgentSessionStatus: String, CaseIterable, Hashable, Sendable, Codable {
    case pending
    case active
    case stopping
    case awaitingInput
    case complete
    case error
    case stale

    /// The pill label, as Linear's web app writes it.
    public var title: String {
        switch self {
        case .pending: "Pending"
        case .active: "Active"
        case .stopping: "Stopping"
        case .awaitingInput: "Awaiting input"
        case .complete: "Complete"
        case .error: "Error"
        case .stale: "Stale"
        }
    }

    /// `active` and `awaitingInput`: the agent is working or waiting on you.
    public var isRunning: Bool {
        self == .active || self == .awaitingInput
    }

    /// The session will not change again unless someone prompts it.
    public var isFinished: Bool {
        self == .complete || self == .error || self == .stale
    }
}

/// The issue a session works on.
public struct LinearAgentSessionIssue: Hashable, Sendable, Codable {
    public var id: String
    public var identifier: String
    public var title: String
    public var url: URL?

    public var project: LinearAgentSessionProject?

    public init(
        id: String,
        identifier: String,
        title: String,
        url: URL? = nil,
        project: LinearAgentSessionProject? = nil
    ) {
        self.id = id
        self.identifier = identifier
        self.title = title
        self.url = url
        self.project = project
    }
}

public struct LinearAgentSessionProject: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var name: String
    public var color: String?

    public init(id: String, name: String, color: String? = nil) {
        self.id = id
        self.name = name
        self.color = color
    }
}

/// One of a session's `externalLinks`.
public struct LinearAgentSessionLink: Hashable, Sendable, Codable {
    public var label: String
    public var url: URL

    public init(label: String, url: URL) {
        self.label = label
        self.url = url
    }

    /// `https://github.com/<owner>/<repo>/pull/<n>` and deeper paths.
    public var isPullRequest: Bool {
        let parts = url.pathComponents.filter { $0 != "/" }
        return url.host?.lowercased() == "github.com" && parts.count >= 4 && parts[2] == "pull"
            && Int(parts[3]) != nil
    }

    /// "PR #48" for a pull request link, else the agent's label.
    public var title: String {
        let parts = url.pathComponents.filter { $0 != "/" }
        if isPullRequest {
            return "PR #\(parts[3])"
        }
        return label.isEmpty ? (url.host ?? url.absoluteString) : label
    }
}

/// One step of the plan an agent publishes with `agentSessionUpdate`.
public struct LinearAgentPlanStep: Hashable, Sendable, Codable {
    public enum Status: String, Hashable, Sendable, Codable {
        case pending
        case inProgress
        case completed
        case canceled
    }

    public var content: String
    public var status: Status

    public init(content: String, status: Status) {
        self.content = content
        self.status = status
    }
}

/// One entry of a session's timeline (`AgentActivity`).
public struct LinearAgentActivity: Identifiable, Hashable, Sendable, Codable {
    public enum Content: Hashable, Sendable, Codable {
        case thought(String)
        /// A tool call: `action` is the verb ("Read"), `parameter` what it
        /// acted on, `result` its outcome once it finished.
        case action(action: String, parameter: String, result: String?)
        case response(String)
        case error(String)
        /// The agent asks the user something; the session is `awaitingInput`.
        case elicitation(String)
        /// A person's message to the agent, created by Linear from a comment
        /// in the session thread (or Linear's Stop button).
        case prompt(String)
        /// A content type this LinUI doesn't know yet.
        case unsupported(String)
    }

    public var preview: String? {
        let text = switch content {
        case let .thought(body), let .response(body), let .error(body), let .elicitation(body),
             let .prompt(body):
            body
        case let .action(action, parameter, _):
            "\(action) \(parameter)"
        case .unsupported:
            ""
        }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(240))
    }

    /// `AgentActivitySignal`: how the agent should read a prompt.
    public enum Signal: String, Hashable, Sendable, Codable {
        case auth
        case `continue`
        case select
        case stop
    }

    public var id: String
    public var createdAt: Date
    public var content: Content
    /// Thoughts and actions the agent marked as replaced by its next activity.
    public var ephemeral: Bool
    public var signal: Signal?
    /// Who created it: the agent, or the person for a prompt.
    public var author: Person?
    public var sourceCommentID: String?

    public init(
        id: String,
        createdAt: Date,
        content: Content,
        ephemeral: Bool = false,
        signal: Signal? = nil,
        author: Person? = nil,
        sourceCommentID: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.content = content
        self.ephemeral = ephemeral
        self.signal = signal
        self.author = author
        self.sourceCommentID = sourceCommentID
    }
}

/// A session with its timeline, as the panel's detail shows it.
public struct LinearAgentSessionDetail: Hashable, Sendable {
    public var session: LinearAgentSession
    /// Oldest first.
    public var activities: [LinearAgentActivity]
    public var threadMessages: [LinearAgentActivity]

    public init(
        session: LinearAgentSession,
        activities: [LinearAgentActivity],
        threadMessages: [LinearAgentActivity] = []
    ) {
        self.session = session
        self.activities = activities
        self.threadMessages = threadMessages
    }

    /// What the timeline draws: oldest first, without ephemeral activities
    /// a later one replaced. The last activity stays even when ephemeral, so
    /// "Reading KeychainItem.swift…" shows while it runs.
    public var timeline: [LinearAgentActivity] {
        let sorted = activities.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        return sorted.enumerated().compactMap { index, activity in
            activity.ephemeral && index < sorted.count - 1 ? nil : activity
        }
    }
}
