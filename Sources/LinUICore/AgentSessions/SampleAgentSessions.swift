import Foundation

/// Agent sessions for the sample workspace, on its sample issues, so the
/// Agent sessions panel can be shown without signing in. Nothing leaves the
/// machine.
public enum SampleAgentSessions {
    static let paws = Person(id: "agent-paws", displayName: "Paws", avatarURL: nil)
    static let cursor = Person(id: "agent-cursor", displayName: "Cursor", avatarURL: nil)
    static let codex = Person(id: "agent-codex", displayName: "Codex", avatarURL: nil)

    private static let atlas = LinearAgentSessionProject(
        id: "atlas-sync", name: "Atlas Sync", color: SampleWorkspace.projectColors["atlas-sync"]
    )

    public static func details(now: Date) -> [LinearAgentSessionDetail] {
        let sessions = [
            working(now: now),
            running(now: now),
            finished(now: now),
            codexRun(now: now),
            queued(now: now),
        ]
        return sessions.map { detail in
            var preview = detail
            preview.session.latestActivity = (detail.openQuestion ?? detail.timeline.last)?.preview
            return preview
        }
    }

    private static func running(now: Date) -> LinearAgentSessionDetail {
        let started = now.addingTimeInterval(-240)
        let updated = now.addingTimeInterval(-40)
        let session = LinearAgentSession(
            id: "sample-session-billing",
            status: .active,
            agent: paws,
            creator: SampleWorkspace.viewer,
            issue: LinearAgentSessionIssue(
                id: "billing-issue-0",
                identifier: "BIL-100",
                title: "Invoice PDF drops the tax line",
                project: LinearAgentSessionProject(
                    id: "billing-v2", name: "Billing v2", color: SampleWorkspace.projectColors["billing-v2"]
                )
            ),
            externalLinks: [
                LinearAgentSessionLink(
                    label: "Pull request",
                    url: URL(string: "https://github.com/northwind/billing/pull/42") ??
                        URL(fileURLWithPath: "/")
                ),
            ],
            createdAt: started,
            updatedAt: updated,
            startedAt: started
        )
        let activity = LinearAgentActivity(
            id: "sample-billing-activity",
            createdAt: updated,
            content: .thought("Running the invoice rendering tests"),
            author: paws
        )
        return LinearAgentSessionDetail(session: session, activities: [activity])
    }

    private static func queued(now: Date) -> LinearAgentSessionDetail {
        let created = now.addingTimeInterval(-75)
        let session = LinearAgentSession(
            id: "sample-session-shortcuts",
            status: .pending,
            agent: codex,
            creator: SampleWorkspace.viewer,
            issue: LinearAgentSessionIssue(
                id: "none-issue-0",
                identifier: "ARC-100",
                title: "Keyboard shortcut cheatsheet is stale"
            ),
            createdAt: created,
            updatedAt: created
        )
        let activity = LinearAgentActivity(
            id: "sample-shortcuts-activity",
            createdAt: created,
            content: .prompt("Update the shortcuts in the cheatsheet."),
            author: SampleWorkspace.viewer
        )
        return LinearAgentSessionDetail(session: session, activities: [activity])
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
                title: "Sync conflicts drop offline edits",
                project: atlas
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
                title: "Retry queue ignores Retry-After header",
                project: atlas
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
                title: "Add telemetry for sync latency",
                project: atlas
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

    private let sessions: [LinearAgentSessionDetail]

    public init(now: Date = .now) {
        sessions = SampleAgentSessions.details(now: now)
    }

    public func fetchSessions(limit: Int) async throws -> [LinearAgentSession] {
        Array(sessions.map(\.session).prefix(limit))
    }

    public func fetchSession(id: String) async throws -> LinearAgentSessionDetail {
        guard let detail = sessions.first(where: { $0.session.id == id })
        else {
            throw NotFound()
        }
        return detail
    }
}
