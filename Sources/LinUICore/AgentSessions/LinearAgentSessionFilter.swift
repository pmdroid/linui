import Foundation

/// Which sessions the Linear agents tab lists. Linear's public
/// `agentSessions` query takes no filter and `Issue` has no `agentSessions`
/// field, so every filter runs on the client over the workspace's sessions.
public struct LinearAgentSessionFilter: Hashable, Sendable, Codable {
    public enum Scope: String, CaseIterable, Hashable, Sendable, Codable, Identifiable {
        /// Sessions the signed-in person started (`creator`).
        case mine
        /// Sessions on the issue open in the main window.
        case thisIssue
        /// Every session in the workspace the token can read.
        case workspace

        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .mine: "Mine"
            case .thisIssue: "This issue"
            case .workspace: "All"
            }
        }
    }

    public enum StatusFilter: String, CaseIterable, Hashable, Sendable, Codable, Identifiable {
        case any
        /// `active` or `awaitingInput`.
        case running
        case awaitingInput
        /// `complete`, `error` or `stale`.
        case finished

        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .any: "Any status"
            case .running: "Running"
            case .awaitingInput: "Awaiting input"
            case .finished: "Finished"
            }
        }

        func matches(_ session: LinearAgentSession) -> Bool {
            switch self {
            case .any: true
            case .running: session.isRunning
            case .awaitingInput: session.status == .awaitingInput && session.dismissedAt == nil
            case .finished: session.status.isFinished || session.dismissedAt != nil
            }
        }
    }

    public var scope: Scope
    public var status: StatusFilter

    public init(scope: Scope = .workspace, status: StatusFilter = .any) {
        self.scope = scope
        self.status = status
    }

    /// The sessions to list: running ones first, then the most recently
    /// updated.
    ///
    /// - Parameters:
    ///   - viewerID: the signed-in Linear user, for Mine. Nil matches nothing.
    ///   - issueID: the issue open in the main window, for This issue. Nil
    ///     matches nothing.
    public func apply(
        to sessions: [LinearAgentSession],
        viewerID: String?,
        issueID: String?
    ) -> [LinearAgentSession] {
        LinearAgentSessionList.sorted(sessions.filter { session in
            status.matches(session) && scopeMatches(session, viewerID: viewerID, issueID: issueID)
        })
    }

    private func scopeMatches(_ session: LinearAgentSession, viewerID: String?, issueID: String?) -> Bool {
        switch scope {
        case .mine:
            guard let viewerID else {
                return false
            }
            return session.creator?.id == viewerID
        case .thisIssue:
            guard let issueID else {
                return false
            }
            return session.issue?.id == issueID
        case .workspace:
            return true
        }
    }
}

/// Counts and lookups over a workspace's sessions.
public enum LinearAgentSessionList {
    /// Running first, then by `updatedAt`, newest first.
    public static func sorted(_ sessions: [LinearAgentSession]) -> [LinearAgentSession] {
        sessions.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning {
                return lhs.isRunning
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id < rhs.id
        }
    }

    /// The toolbar and menu bar count: sessions that are `active` or
    /// `awaitingInput` and not dismissed.
    public static func runningCount(_ sessions: [LinearAgentSession]) -> Int {
        sessions.count(where: \.isRunning)
    }

    public static func awaitingInputCount(_ sessions: [LinearAgentSession], viewerID: String?) -> Int {
        guard let viewerID else { return 0 }
        return sessions.count { session in
            session.creator?.id == viewerID && LinearAgentSessionFilter.StatusFilter.awaitingInput
                .matches(session)
        }
    }

    /// The session the issue's chip describes: one awaiting input before an
    /// active one, then the newest. Nil when no agent is working on it.
    public static func runningSession(
        forIssueID issueID: String?,
        in sessions: [LinearAgentSession]
    ) -> LinearAgentSession? {
        guard let issueID else {
            return nil
        }
        return sessions
            .filter { $0.isRunning && $0.issue?.id == issueID }
            .max { lhs, rhs in
                let left = lhs.status == .awaitingInput ? 1 : 0
                let right = rhs.status == .awaitingInput ? 1 : 0
                return left != right ? left < right : lhs.updatedAt < rhs.updatedAt
            }
    }

    /// Merges a fresh page into the known sessions: fresh rows replace
    /// cached ones with the same ID, and at most `limit` remain, newest first.
    public static func merged(
        fresh: [LinearAgentSession],
        limit: Int
    ) -> [LinearAgentSession] {
        var byID: [String: LinearAgentSession] = [:]
        for session in fresh {
            if let existing = byID[session.id], existing.updatedAt > session.updatedAt {
                continue
            }
            byID[session.id] = session
        }
        let newest = byID.values.sorted { lhs, rhs in
            lhs.updatedAt != rhs.updatedAt ? lhs.updatedAt > rhs.updatedAt : lhs.id < rhs.id
        }
        return Array(newest.prefix(limit))
    }
}
