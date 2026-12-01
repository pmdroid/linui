import Foundation

/// Sample notifications, one or more for each shape the detail pane renders:
/// mentions with Markdown, a reply with its parent, a reaction, a project
/// update and a comment on it, review requests, and a type LinUI doesn't know.
extension SampleWorkspace {
    static let atlasSync: [InboxItem] = [
        note(
            id: "n-arc-482-mention",
            actorID: "maya",
            actor: "Maya Chen",
            type: "issueCommentMention",
            minutes: 4,
            title: "Sync conflicts drop offline edits",
            body: """
            @Pascal can you sanity-check the merge strategy before I ask for a full review?

            The resolver now runs in three steps:

            1. Compare the `VectorClock` of both edits.
            2. Keep the newer edit when one clock dominates.
            3. Otherwise open a conflict banner, see ARC-459.

            ```swift
            if local.clock.dominates(remote.clock) {
                return .keepLocal
            }
            ```

            - [x] Unit tests for concurrent title edits
            - [ ] Repro on the iPad build

            Background: [CRDT notes](https://crdt.tech) and \
            https://linear.app/northwind/issue/ARC-466/tombstones-never-garbage-collected
            """,
            issueID: "issue-arc-482",
            identifier: "ARC-482",
            commentID: "c-maya"
        ),
        note(
            id: "n-arc-477",
            actorID: "jonas",
            actor: "Jonas Weber",
            type: "issueNewComment",
            minutes: 18,
            title: "Retry queue ignores Retry-After header",
            body: "Repro'd on staging, backoff resets to **1s** after every `429`.",
            parent: MessageBody(
                author: viewer,
                body: "Does the queue read `Retry-After` at all, or only our own backoff?",
                createdAt: ago(minutes: 40)
            ),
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
            issueID: "issue-arc-471",
            identifier: "ARC-471"
        ),
        note(
            id: "n-arc-488",
            actorID: "leo",
            actor: "Leo Duarte",
            type: "issueAssignedToYou",
            minutes: 180,
            title: "Add telemetry for sync latency",
            issueID: "issue-arc-488",
            identifier: "ARC-488",
            unread: false
        ),
        note(
            id: "n-arc-466",
            actorID: "leo",
            actor: "Leo Duarte",
            type: "issueCommentReaction",
            minutes: 1500,
            title: "Tombstones never garbage-collected",
            reaction: "👍",
            reactedTo: MessageBody(
                author: viewer,
                body: "Let's sweep tombstones older than 30 days during the nightly compaction.",
                createdAt: ago(minutes: 1600)
            ),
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
            projectUpdate: """
            ## On track

            Vector clocks land this week; **beta opens Dec 9**.

            - Conflict banner copy is final
            - Telemetry for sync latency ships behind a flag

            > Risk: the iPad build still needs a repro of ARC-482.
            """,
            unread: false
        ),
        note(
            id: "n-atlas-week-48-comment",
            actorID: "priya",
            actor: "Priya Raman",
            type: "projectUpdateNewComment",
            category: .project,
            minutes: 3900,
            title: "Atlas Sync · week 48",
            body: "Can we add the beta invite list to the update? @Sam",
            projectUpdate: "Vector clocks land this week; **beta opens Dec 9**.",
            unread: false
        ),
        note(
            id: "n-arc-459",
            actorID: "sam",
            actor: "Sam Okafor",
            type: "issueComment",
            minutes: 6000,
            title: "Conflict banner copy is confusing",
            body: "Shortened it to *Edited on another device*.",
            issueID: "issue-arc-459",
            identifier: "ARC-459",
            unread: false
        ),
        note(
            id: "n-arc-455",
            actorID: "linear",
            actor: "Linear",
            type: "issueSlaFollowUp",
            minutes: 7000,
            title: "Sync badge stays orange",
            issueID: "issue-arc-455",
            identifier: "ARC-455",
            unread: false
        ),
    ]

    static let reviews: [InboxItem] = [
        note(
            id: "n-review-1287",
            actorID: "maya",
            actor: "Maya Chen",
            type: "pullRequestReviewRequested",
            category: .pullRequest,
            minutes: 26,
            title: "northwind/atlas-sync #1287",
            body: "fix: resolve conflicts with vector clocks",
            projectID: nil,
            projectName: nil,
            pullRequestID: "pr-1287",
            // Opens the sample pull request. #442 below has only Linear's
            // opaque pull request ID, like a live row, so it shows why
            // LinUI can't open it.
            url: sampleURL("https://github.com/northwind/atlas-sync/pull/1287")
        ),
        note(
            id: "n-review-442",
            actorID: "priya",
            actor: "Priya Raman",
            type: "pullRequestReviewRequested",
            category: .pullRequest,
            minutes: 90,
            title: "northwind/billing #442",
            body: "fix: keep tax lines on invoice PDFs",
            projectID: nil,
            projectName: nil,
            pullRequestID: "pr-442"
        ),
    ]

    static let other: [InboxItem] = [
        note(
            id: "n-doc-export",
            actorID: "linear",
            actor: "Linear",
            type: "workspaceExportFinished",
            category: .system,
            minutes: 240,
            title: "Workspace export finished",
            body: "The Northwind export is ready to download.",
            projectID: nil,
            projectName: nil
        ),
    ]
}
