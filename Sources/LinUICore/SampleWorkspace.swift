import Foundation

/// Serves the sample inbox to `PollScheduler` until sign-in provides a real client.
public struct SampleInboxFetcher: InboxFetching {
    public init() {}

    public func fetchInbox() async throws -> InboxFetchResult {
        InboxFetchResult(items: SampleWorkspace.items)
    }
}

/// Fictional Northwind inbox used by the placeholder window.
/// Names, projects, and issues are sample data, not a live workspace.
public enum SampleWorkspace {
    public static let name = "Northwind"
    public static let viewerName = "Pascal M."
    public static let viewer = Person(id: "pascal", displayName: viewerName, avatarURL: nil)

    public static let projectColors: [String: String] = [
        "atlas-sync": "#5E6AD2",
        "billing-v2": "#F2C94C",
        "mobile-onboarding": "#4CB782",
        "search-revamp": "#F2994A",
    ]

    public static let items: [InboxItem] =
        atlasSync
            + issueItems(
                idPrefix: "billing",
                identifierPrefix: "BIL",
                projectID: "billing-v2",
                projectName: "Billing v2",
                titles: [
                    "Invoice PDF drops the tax line",
                    "Webhook retries stamp the wrong customer",
                    "Proration ignores a paused subscription",
                ],
                startingMinutesAgo: 200
            )
            + issueItems(
                idPrefix: "mobile",
                identifierPrefix: "MOB",
                projectID: "mobile-onboarding",
                projectName: "Mobile Onboarding",
                titles: [
                    "Welcome screen skips the workspace name",
                    "Push permission prompt fires twice",
                    "Offline tour never marks complete",
                    "Avatar crop loses the face",
                    "Magic link opens the wrong team",
                ],
                startingMinutesAgo: 320
            )
            + issueItems(
                idPrefix: "search",
                identifierPrefix: "SRH",
                projectID: "search-revamp",
                projectName: "Search Revamp",
                titles: [
                    "Recent issues ignore the project filter",
                    "Cmd-K ranking favors archived docs",
                ],
                startingMinutesAgo: 480
            )
            + issueItems(
                idPrefix: "none",
                identifierPrefix: "ARC",
                projectID: nil,
                projectName: nil,
                titles: [
                    "Keyboard shortcut cheatsheet is stale",
                    "Notification sound plays twice",
                    "Empty states use the wrong icon",
                    "Time zone jumps on travel",
                ],
                startingMinutesAgo: 600
            )
            + reviews
            + other

    public static let details: [String: IssueDetail] = [
        "issue-arc-482": arc482,
    ]

    private static let actors = [
        "Priya Raman",
        "Jonas Weber",
        "Leo Duarte",
        "Sam Okafor",
        "Maya Chen",
    ]

    private static let atlasSync: [InboxItem] = [
        note(
            id: "n-arc-482-mention",
            actorID: "maya",
            actor: "Maya Chen",
            type: "issueMention",
            minutes: 4,
            title: "Sync conflicts drop offline edits",
            snippet: "@Pascal can you sanity-check the merge strategy before I ask for a full review?",
            issueID: "issue-arc-482",
            identifier: "ARC-482",
            commentID: "c-maya"
        ),
        note(
            id: "n-arc-477",
            actorID: "jonas",
            actor: "Jonas Weber",
            type: "issueComment",
            minutes: 18,
            title: "Retry queue ignores Retry-After header",
            snippet: "Repro'd on staging, backoff resets to 1s.",
            issueID: "issue-arc-477",
            identifier: "ARC-477"
        ),
        note(
            id: "n-arc-482-review",
            actorID: "maya",
            actor: "Maya Chen",
            type: "issueReviewRequested",
            minutes: 26,
            title: "Sync conflicts drop offline edits",
            snippet: "PR #1287 fix: resolve conflicts with vector clocks",
            issueID: "issue-arc-482",
            identifier: "ARC-482"
        ),
        note(
            id: "n-arc-471",
            actorID: "priya",
            actor: "Priya Raman",
            type: "issueStatusChanged",
            minutes: 60,
            title: "Batch upload for attachment sync",
            snippet: "Moved to In Review.",
            issueID: "issue-arc-471",
            identifier: "ARC-471"
        ),
        note(
            id: "n-arc-488",
            actorID: "leo",
            actor: "Leo Duarte",
            type: "issueComment",
            minutes: 180,
            title: "Add telemetry for sync latency",
            snippet: "Assigned the issue to you.",
            issueID: "issue-arc-488",
            identifier: "ARC-488",
            unread: false
        ),
        note(
            id: "n-arc-466",
            actorID: "leo",
            actor: "Leo Duarte",
            type: "issueComment",
            minutes: 1500,
            title: "Tombstones never garbage-collected",
            snippet: "Reacted to your comment.",
            issueID: "issue-arc-466",
            identifier: "ARC-466",
            unread: false
        ),
        note(
            id: "n-atlas-week-48",
            actorID: "sam",
            actor: "Sam Okafor",
            type: "projectUpdateCreated",
            category: .project,
            minutes: 4000,
            title: "Atlas Sync · week 48",
            snippet: "Vector clocks land this week; beta opens Dec 9.",
            unread: false
        ),
        note(
            id: "n-arc-459",
            actorID: "sam",
            actor: "Sam Okafor",
            type: "issueComment",
            minutes: 6000,
            title: "Conflict banner copy is confusing",
            snippet: "Shortened it to Edited on another device.",
            issueID: "issue-arc-459",
            identifier: "ARC-459",
            unread: false
        ),
    ]

    private static let reviews: [InboxItem] = [
        note(
            id: "n-review-1287",
            actorID: "maya",
            actor: "Maya Chen",
            type: "pullRequestReviewRequested",
            category: .pullRequest,
            minutes: 26,
            title: "northwind/atlas-sync #1287",
            snippet: "fix: resolve conflicts with vector clocks",
            projectID: nil,
            projectName: nil,
            pullRequestID: "pr-1287"
        ),
        note(
            id: "n-review-442",
            actorID: "priya",
            actor: "Priya Raman",
            type: "pullRequestReviewRequested",
            category: .pullRequest,
            minutes: 90,
            title: "northwind/billing #442",
            snippet: "fix: keep tax lines on invoice PDFs",
            projectID: nil,
            projectName: nil,
            pullRequestID: "pr-442"
        ),
    ]

    private static let other: [InboxItem] = [
        note(
            id: "n-doc-export",
            actorID: "linear",
            actor: "Linear",
            type: "documentComment",
            category: .document,
            minutes: 240,
            title: "Workspace export finished",
            snippet: "The Northwind export is ready to download.",
            projectID: nil,
            projectName: nil
        ),
    ]

    private static let arc482 = IssueDetail(
        id: "issue-arc-482",
        identifier: "ARC-482",
        title: "Sync conflicts drop offline edits",
        url: sampleURL("https://linear.app/northwind/issue/ARC-482"),
        descriptionText: """
        When two devices edit the same record while one is offline, the device that \
        syncs last wins and the other edit is lost without a warning. Reported by 14 \
        beta users this week.

        Expected: concurrent edits are merged, or the user sees a conflict banner.
        Actual: the older edit disappears.
        """,
        priorityLabel: "Urgent",
        dueDate: "2026-12-04",
        stateName: "In Progress",
        stateType: "started",
        stateColor: "#F2C94C",
        assignee: viewer,
        labels: [
            IssueLabel(name: "Bug", color: "#EB5757"),
            IssueLabel(name: "Sync engine", color: "#5E6AD2"),
        ],
        projectName: "Atlas Sync",
        teamKey: "ARC",
        comments: [
            IssueComment(
                id: "c-priya",
                body: """
                Repro steps: airplane mode on iPad, edit title, edit same title \
                on Mac, reconnect iPad. iPad edit is gone.
                """,
                createdAt: ago(minutes: 2800),
                url: nil,
                parentID: nil,
                author: Person(id: "priya", displayName: "Priya Raman", avatarURL: nil)
            ),
            IssueComment(
                id: "c-jonas",
                body: "We already ship a Lamport counter per record, so vector clocks shouldn't need a migration.",
                createdAt: ago(minutes: 1400),
                url: nil,
                parentID: "c-priya",
                author: Person(id: "jonas", displayName: "Jonas Weber", avatarURL: nil)
            ),
            IssueComment(
                id: "c-maya",
                body: "@Pascal can you sanity-check the merge strategy before I ask for a full review?",
                createdAt: ago(minutes: 4),
                url: nil,
                parentID: nil,
                author: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil)
            ),
        ],
        attachments: [
            IssueAttachment(
                id: "att-arc-482-pr",
                title: "fix: resolve conflicts with vector clocks",
                subtitle: "northwind/atlas-sync#1287",
                url: sampleURL("https://github.com/northwind/atlas-sync/pull/1287"),
                sourceType: "github",
                metadata: IssueAttachment.Metadata(
                    number: 1287,
                    status: "open",
                    repository: "northwind/atlas-sync",
                    branch: "maya/vector-clocks",
                    targetBranch: "main"
                )
            ),
        ]
    )

    private static func issueItems(
        idPrefix: String,
        identifierPrefix: String,
        projectID: String?,
        projectName: String?,
        titles: [String],
        startingMinutesAgo: Int
    ) -> [InboxItem] {
        titles.enumerated().map { index, title in
            let actor = actors[index % actors.count]
            return note(
                id: "\(idPrefix)-\(index)",
                actorID: actor.lowercased().replacingOccurrences(of: " ", with: "-"),
                actor: actor,
                type: "issueComment",
                minutes: startingMinutesAgo + (index * 20),
                title: title,
                snippet: "Update on \(title).",
                issueID: "\(idPrefix)-issue-\(index)",
                identifier: "\(identifierPrefix)-\(100 + index)",
                projectID: projectID,
                projectName: projectName
            )
        }
    }

    private static func note(
        id: String,
        actorID: String,
        actor: String,
        type: String,
        category: InboxCategory = .issue,
        minutes: Int,
        title: String,
        snippet: String,
        issueID: String? = nil,
        identifier: String? = nil,
        projectID: String? = "atlas-sync",
        projectName: String? = "Atlas Sync",
        pullRequestID: String? = nil,
        commentID: String? = nil,
        unread: Bool = true
    ) -> InboxItem {
        InboxItem(
            id: id,
            type: type,
            category: category,
            readAt: unread ? nil : ago(minutes: 1),
            createdAt: ago(minutes: minutes),
            actor: Person(id: actorID, displayName: actor, avatarURL: nil),
            title: title,
            snippet: snippet,
            issueID: issueID,
            issueIdentifier: identifier,
            projectID: projectID,
            projectName: projectName,
            pullRequestID: pullRequestID,
            commentID: commentID
        )
    }

    private static func ago(minutes: Int) -> Date {
        Date().addingTimeInterval(TimeInterval(-minutes * 60))
    }

    private static func sampleURL(_ string: String) -> URL {
        guard let url = URL(string: string) else {
            preconditionFailure("Invalid sample URL \(string)")
        }
        return url
    }
}
