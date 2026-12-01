import Foundation

/// Sample issue details for the placeholder window.
public extension SampleWorkspace {
    /// The full ARC-482 sample, or a short issue built from the sample inbox row.
    static func detail(forIssueID id: String) -> IssueDetail? {
        if let detail = details[id] {
            return detail
        }
        guard let item = items.first(where: { $0.issueID == id }),
              let identifier = item.issueIdentifier
        else {
            return nil
        }
        let teamKey = identifier.split(separator: "-").first.map(String.init) ?? ""
        return IssueDetail(
            id: id,
            identifier: identifier,
            title: item.title,
            url: sampleURL("https://linear.app/northwind/issue/\(identifier)"),
            descriptionText: "Sample issue from the **\(item.projectName ?? "Northwind")** inbox.",
            priorityLabel: "Medium",
            dueDate: nil,
            stateName: "Todo",
            stateType: "unstarted",
            stateColor: "#E2E2E2",
            assignee: viewer,
            labels: [],
            projectName: item.projectName,
            teamKey: teamKey,
            comments: sampleComments(for: item),
            priority: 3,
            branchName: "pascal/\(identifier.lowercased())"
        )
    }

    /// The notification's message as the issue's only comment, keeping the
    /// notification's comment ID so the detail pane can highlight it.
    private static func sampleComments(for item: InboxItem) -> [IssueComment] {
        guard let body = item.message.comment?.body, !body.isEmpty else {
            return []
        }
        return [
            IssueComment(
                id: item.commentID ?? "\(item.id)-comment",
                body: body,
                createdAt: item.createdAt,
                url: nil,
                parentID: nil,
                author: item.actor
            ),
        ]
    }

    internal static let arc482 = IssueDetail(
        id: "issue-arc-482",
        identifier: "ARC-482",
        title: "Sync conflicts drop offline edits",
        url: sampleURL("https://linear.app/northwind/issue/ARC-482"),
        descriptionText: arc482Description,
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
        comments: arc482Comments,
        priority: 1,
        cycle: IssueCycle(id: "cycle-24", number: 24, name: nil, startsAt: nil, endsAt: nil),
        branchName: "pascal/arc-482-sync-conflicts-drop-offline-edits",
        relations: arc482Relations,
        attachments: arc482Attachments
    )

    private static let arc482Description = """
    When two devices edit the same record while one is offline, the device that \
    syncs last wins and the other edit is lost without a warning. Reported by \
    **14 beta users** this week.

    ## Expected
    - Concurrent edits are merged, or
    - the user sees a conflict banner.

    ## Actual
    The older edit disappears. See `SyncEngine.apply(_:)`:

    ```swift
    if remote.updatedAt > local.updatedAt { local = remote }
    ```
    """

    private static let maya = Person(id: "maya", displayName: "Maya Chen", avatarURL: nil)
    private static let priya = Person(id: "priya", displayName: "Priya Raman", avatarURL: nil)
    private static let jonas = Person(id: "jonas", displayName: "Jonas Weber", avatarURL: nil)
    private static let leo = Person(id: "leo", displayName: "Leo Duarte", avatarURL: nil)

    private static let arc482Comments: [IssueComment] = [
        IssueComment(
            id: "c-priya",
            body: """
            Repro steps:
            1. Airplane mode on iPad, edit the title.
            2. Edit the same title on Mac.
            3. Reconnect the iPad. The iPad edit is gone.
            """,
            createdAt: ago(minutes: 2800),
            url: nil,
            parentID: nil,
            author: priya
        ),
        IssueComment(
            id: "c-leo",
            body: "Same on Android with two phones.",
            createdAt: ago(minutes: 2700),
            url: nil,
            parentID: "c-priya",
            author: leo
        ),
        IssueComment(
            id: "c-jonas",
            body: "Do we need a schema migration for vector clocks?",
            createdAt: ago(minutes: 1400),
            url: nil,
            parentID: nil,
            author: jonas,
            resolvedAt: ago(minutes: 1100),
            resolvedBy: priya
        ),
        IssueComment(
            id: "c-priya-clock",
            body: "No. We already ship a Lamport counter per record.",
            createdAt: ago(minutes: 1200),
            url: nil,
            parentID: "c-jonas",
            author: priya
        ),
        IssueComment(
            id: "c-maya",
            body: "@Pascal can you sanity-check the merge strategy before I ask for a full review?",
            createdAt: ago(minutes: 4),
            url: nil,
            parentID: nil,
            author: maya
        ),
    ]

    private static let arc482Relations: [IssueRelation] = [
        IssueRelation(
            id: "rel-490",
            type: "blocks",
            direction: .outgoing,
            issue: RelatedIssue(
                id: "issue-arc-490",
                identifier: "ARC-490",
                title: "Conflict banner for concurrent edits",
                url: sampleURL("https://linear.app/northwind/issue/ARC-490"),
                stateName: "Todo",
                stateType: "unstarted",
                stateColor: "#E2E2E2"
            )
        ),
        IssueRelation(
            id: "rel-470",
            type: "blocks",
            direction: .inverse,
            issue: RelatedIssue(
                id: "issue-arc-470",
                identifier: "ARC-470",
                title: "Persist Lamport counters per record",
                url: sampleURL("https://linear.app/northwind/issue/ARC-470"),
                stateName: "Done",
                stateType: "completed",
                stateColor: "#5E6AD2"
            )
        ),
    ]

    private static let arc482Attachments: [IssueAttachment] = [
        IssueAttachment(
            id: "att-pr-1287",
            title: "fix: resolve conflicts with vector clocks",
            subtitle: "Open · Review required",
            url: sampleURL("https://github.com/northwind/atlas-sync/pull/1287"),
            sourceType: "github",
            metadata: IssueAttachment.Metadata(
                number: 1287,
                status: "open",
                draft: false,
                repository: "northwind/atlas-sync",
                branch: "pascal/arc-482-sync-conflicts-drop-offline-edits",
                targetBranch: "main",
                reviewDecision: "REVIEW_REQUIRED"
            )
        ),
        IssueAttachment(
            id: "att-slack",
            title: "Beta feedback thread",
            subtitle: "#sync-beta",
            url: sampleURL("https://northwind.slack.com/archives/C024/p1764"),
            sourceType: "slack"
        ),
    ]
}

/// Serves sample issues after a short delay so the loading path is visible.
public struct SampleIssueFetcher: IssueDetailFetching {
    public struct NotFound: Error, LocalizedError {
        public var issueID: String

        public var errorDescription: String? {
            "Sample issue \(issueID) does not exist."
        }
    }

    public var delay: Duration

    public init(delay: Duration = .milliseconds(350)) {
        self.delay = delay
    }

    public func fetchIssue(id: String) async throws -> IssueDetail {
        try await Task.sleep(for: delay)
        guard let detail = SampleWorkspace.detail(forIssueID: id) else {
            throw NotFound(issueID: id)
        }
        return detail
    }
}
