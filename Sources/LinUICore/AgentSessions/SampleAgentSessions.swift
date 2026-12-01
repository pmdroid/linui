import Foundation

/// Agent sessions for the sample workspace, on its sample issues, so the
/// Agent sessions panel can be shown without signing in. Nothing leaves the
/// machine.
public enum SampleAgentSessions {
    static let paws = Person(id: "agent-paws", displayName: "Paws", avatarURL: nil)
    static let cursor = Person(id: "agent-cursor", displayName: "Cursor", avatarURL: nil)
    static let codex = Person(id: "agent-codex", displayName: "Codex", avatarURL: nil)

    /// Three sessions: Paws working on ARC-482 and waiting for an answer,
    /// and two finished ones. Times are relative to `now`.
    public static func details(now: Date) -> [LinearAgentSessionDetail] {
        [working(now: now), finished(now: now), codexRun(now: now)]
    }

    private static func working(now: Date) -> LinearAgentSessionDetail {
        let started = now.addingTimeInterval(-180)
        let session = LinearAgentSession(
            id: "sample-session-paws",
            status: .awaitingInput,
            agent: paws,
            creator: SampleWorkspace.viewer,
            issue: LinearAgentSessionIssue(
                id: "issue-arc-482",
                identifier: "ARC-482",
                title: "Sync conflicts drop offline edits"
            ),
            threadCommentID: "sample-session-paws-thread",
            url: URL(string: "https://linear.app"),
            externalLinks: [],
            plan: [
                LinearAgentPlanStep(content: "Reproduce the dropped edit offline", status: .completed),
                LinearAgentPlanStep(
                    content: "Compare vector clocks in ConflictResolver",
                    status: .inProgress
                ),
                LinearAgentPlanStep(content: "Add a test for concurrent offline edits", status: .pending),
            ],
            createdAt: started,
            updatedAt: now.addingTimeInterval(-20),
            startedAt: started
        )
        let activities = [
            LinearAgentActivity(
                id: "sample-paws-1",
                createdAt: started.addingTimeInterval(5),
                content: .thought("The issue says edits made offline vanish after sync. "
                    + "Start with the resolver, then the engine's merge step."),
                author: paws
            ),
            LinearAgentActivity(
                id: "sample-paws-2",
                createdAt: started.addingTimeInterval(30),
                content: .action(
                    action: "Read",
                    parameter: "ConflictResolver.swift",
                    result: "Last-write-wins on equal timestamps drops the offline edit."
                ),
                author: paws
            ),
            LinearAgentActivity(
                id: "sample-paws-3",
                createdAt: started.addingTimeInterval(90),
                content: .response("""
                The offline edit loses because `ConflictResolver` breaks timestamp ties with \
                last-write-wins. Comparing **vector clocks** keeps both edits and merges them.
                """),
                author: paws
            ),
            LinearAgentActivity(
                id: "sample-paws-4",
                createdAt: started.addingTimeInterval(150),
                content: .elicitation(
                    "Merge concurrent edits field by field, or keep both and flag a conflict?"
                ),
                author: paws
            ),
        ]
        return LinearAgentSessionDetail(session: session, activities: activities)
    }

    private static func finished(now: Date) -> LinearAgentSessionDetail {
        let started = now.addingTimeInterval(-18 * 60)
        let session = LinearAgentSession(
            id: "sample-session-cursor",
            status: .complete,
            agent: cursor,
            creator: SampleWorkspace.viewer,
            issue: LinearAgentSessionIssue(
                id: "issue-arc-477",
                identifier: "ARC-477",
                title: "Retry queue ignores Retry-After header"
            ),
            threadCommentID: "sample-session-cursor-thread",
            url: URL(string: "https://linear.app"),
            externalLinks: [
                LinearAgentSessionLink(
                    label: "Pull request",
                    url: URL(string: "https://github.com/northwind/atlas-sync/pull/1290")
                        ?? URL(fileURLWithPath: "/")
                ),
            ],
            summary: "Honors Retry-After in the retry queue",
            createdAt: started,
            updatedAt: now.addingTimeInterval(-15 * 60),
            startedAt: started,
            endedAt: now.addingTimeInterval(-15 * 60)
        )
        let activities = [
            LinearAgentActivity(
                id: "sample-cursor-1",
                createdAt: started.addingTimeInterval(20),
                content: .action(action: "Edit", parameter: "RetryQueue.swift", result: "+18 −4"),
                author: cursor
            ),
            LinearAgentActivity(
                id: "sample-cursor-2",
                createdAt: started.addingTimeInterval(160),
                content: .response(
                    "Opened a pull request: the queue now waits for `Retry-After` before retrying."
                ),
                author: cursor
            ),
        ]
        return LinearAgentSessionDetail(session: session, activities: activities)
    }

    private static func codexRun(now: Date) -> LinearAgentSessionDetail {
        let started = now.addingTimeInterval(-3600)
        let session = LinearAgentSession(
            id: "sample-session-codex",
            status: .error,
            agent: codex,
            creator: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil),
            issue: LinearAgentSessionIssue(
                id: "issue-arc-488",
                identifier: "ARC-488",
                title: "Add telemetry for sync latency"
            ),
            threadCommentID: "sample-session-codex-thread",
            url: URL(string: "https://linear.app"),
            createdAt: started,
            updatedAt: started.addingTimeInterval(240),
            startedAt: started,
            endedAt: started.addingTimeInterval(240)
        )
        let activities = [
            LinearAgentActivity(
                id: "sample-codex-1",
                createdAt: started.addingTimeInterval(200),
                content: .error("The repository could not be cloned: access denied."),
                author: codex
            ),
        ]
        return LinearAgentSessionDetail(session: session, activities: activities)
    }
}

/// Serves `SampleAgentSessions` offline.
public struct SampleLinearAgentSessions: LinearAgentSessionFetching {
    public struct NotFound: Error, LocalizedError {
        public var errorDescription: String? {
            "Agent session not found."
        }
    }

    public init() {}

    public func fetchSessions(limit: Int) async throws -> [LinearAgentSession] {
        Array(SampleAgentSessions.details(now: Date()).map(\.session).prefix(limit))
    }

    public func fetchSession(id: String) async throws -> LinearAgentSessionDetail {
        guard let detail = SampleAgentSessions.details(now: Date()).first(where: { $0.session.id == id })
        else {
            throw NotFound()
        }
        return detail
    }
}
