import Foundation
@testable import LinUICore
import Testing

/// The detail pane's view of `CommentThreading` threads. Grouping itself is
/// covered by `CommentThreadingTests`.
struct CommentThreadDetailTests {
    @Test func rootAndRepliesSplitTheThread() throws {
        let thread = try #require(CommentThreading.threads([
            comment("root", minute: 0),
            comment("reply-b", minute: 20, parent: "root"),
            comment("reply-a", minute: 10, parent: "root"),
        ]).first)
        #expect(thread.root?.id == "root")
        #expect(thread.replies.map(\.id) == ["reply-a", "reply-b"])
        #expect(thread.contains(commentID: "reply-b"))
        #expect(!thread.contains(commentID: "missing"))
    }

    @Test func resolvedRootMarksTheThread() {
        var root = comment("root", minute: 0)
        root.resolvedAt = Date(timeIntervalSince1970: 1_800_000_900)
        let threads = CommentThreading.threads([
            root,
            comment("reply", minute: 1, parent: "root"),
            comment("open", minute: 2),
        ])
        #expect(threads.map(\.isResolved) == [true, false])
    }

    @Test func threadWithoutItsLoadedRootIsNotResolved() throws {
        let thread = try #require(CommentThreading.threads([
            comment("orphan", minute: 5, parent: "not-loaded"),
        ]).first)
        #expect(thread.id == "not-loaded")
        #expect(thread.root == nil)
        #expect(thread.replies.map(\.id) == ["orphan"])
        #expect(!thread.isResolved)
        #expect(thread.contains(commentID: "not-loaded"))
    }

    @Test func detailThreadsUseCommentThreading() {
        let detail = SampleWorkspace.arc482
        #expect(detail.commentThreads == CommentThreading.threads(detail.comments))
    }
}

struct LinkedPullRequestTests {
    @Test func githubAttachmentWithMetadataIsAPullRequest() throws {
        let pullRequest = try #require(attachment(
            sourceType: "github",
            url: "https://github.com/acme/linui/pull/128",
            metadata: .init(
                number: 128,
                status: "open",
                draft: false,
                repository: "acme/linui",
                branch: "fix-session",
                targetBranch: "main",
                reviewDecision: "REVIEW_REQUIRED"
            )
        ).pullRequest)
        #expect(pullRequest.number == 128)
        #expect(pullRequest.reference == "acme/linui#128")
        #expect(pullRequest.status == .open)
        #expect(pullRequest.branch == "fix-session")
        #expect(pullRequest.reviewDecisionLabel == "Review required")
        #expect(pullRequest.id == "att")
    }

    @Test func githubAttachmentFallsBackToTheURL() throws {
        let pullRequest = try #require(attachment(
            sourceType: "github",
            url: "https://github.com/acme/linui/pull/42/files"
        ).pullRequest)
        #expect(pullRequest.number == 42)
        #expect(pullRequest.repository == "acme/linui")
        #expect(pullRequest.status == .unknown)
    }

    @Test func onlyGithubSourceTypeCounts() {
        let url = "https://github.com/acme/linui/pull/42"
        #expect(attachment(sourceType: "slack", url: url).pullRequest == nil)
        #expect(attachment(sourceType: nil, url: url).pullRequest == nil)
        #expect(attachment(sourceType: "GitHub", url: url).pullRequest != nil)
    }

    @Test func githubAttachmentThatIsNotAPullRequestIsIgnored() {
        #expect(attachment(sourceType: "github", url: "https://github.com/acme/linui/issues/7")
            .pullRequest == nil)
        #expect(attachment(sourceType: "github", url: "https://github.com/acme/linui/commit/abc")
            .pullRequest == nil)
    }

    @Test func statusMapping() {
        func status(_ raw: String?, draft: Bool? = nil) -> LinkedPullRequest.Status? {
            attachment(
                sourceType: "github",
                url: "https://github.com/a/b/pull/1",
                metadata: .init(status: raw, draft: draft)
            ).pullRequest?.status
        }
        #expect(status("merged") == .merged)
        #expect(status("closed") == .closed)
        #expect(status("open", draft: true) == .draft)
        #expect(status("draft") == .draft)
        #expect(status("inReview") == .open)
        #expect(status(nil) == .unknown)
        #expect(status("merged", draft: true) == .merged)
    }

    @Test func detailSplitsPullRequestsFromOtherAttachments() {
        var detail = SampleWorkspace.arc482
        detail.attachments = [
            attachment(id: "pr", sourceType: "github", url: "https://github.com/a/b/pull/1"),
            attachment(id: "doc", sourceType: "slack", url: "https://slack.com/x"),
        ]
        #expect(detail.linkedPullRequests.map(\.id) == ["pr"])
        #expect(detail.otherAttachments.map(\.id) == ["doc"])
    }
}

struct IssueRelationTests {
    @Test func labelsDependOnDirection() {
        #expect(relation("blocks", .outgoing).label == "Blocks")
        #expect(relation("blocks", .inverse).label == "Blocked by")
        #expect(relation("duplicate", .outgoing).label == "Duplicate of")
        #expect(relation("duplicate", .inverse).label == "Duplicated by")
        #expect(relation("related", .inverse).label == "Related")
        #expect(relation("similar", .outgoing).label == "Similar")
        #expect(relation("custom", .outgoing).label == "custom")
    }

    @Test func blockersSortFirst() {
        var detail = SampleWorkspace.arc482
        detail.relations = [
            relation("related", .outgoing, identifier: "ARC-1"),
            relation("blocks", .outgoing, identifier: "ARC-2"),
            relation("blocks", .inverse, identifier: "ARC-3"),
        ]
        #expect(detail.sortedRelations.map(\.issue.identifier) == ["ARC-3", "ARC-2", "ARC-1"])
    }

    @Test func cycleNameFallsBackToItsNumber() {
        #expect(IssueCycle(id: "c", number: 24, name: nil, startsAt: nil, endsAt: nil)
            .displayName == "Cycle 24")
        #expect(IssueCycle(id: "c", number: 24, name: " ", startsAt: nil, endsAt: nil)
            .displayName == "Cycle 24")
        #expect(IssueCycle(id: "c", number: 24, name: "Polish", startsAt: nil, endsAt: nil)
            .displayName == "Polish")
    }
}

struct SampleIssueTests {
    @Test func mentionPointsAtACommentInTheSampleIssue() throws {
        let mention = try #require(SampleWorkspace.items.first { $0.id == "n-arc-482-mention" })
        let issueID = try #require(mention.issueID)
        let detail = try #require(SampleWorkspace.detail(forIssueID: issueID))
        let commentID = try #require(mention.commentID)
        #expect(detail.comment(id: commentID) != nil)
        #expect(detail.linkedPullRequests.map(\.number) == [1287])
        #expect(detail.commentThreads.contains { $0.isResolved })
        #expect(detail.commentThreads.contains { !$0.replies.isEmpty })
    }

    @Test func everySampleIssueRowHasADetail() {
        for item in SampleWorkspace.items {
            guard let issueID = item.issueID else {
                continue
            }
            #expect(SampleWorkspace.detail(forIssueID: issueID)?.identifier == item.issueIdentifier)
        }
        #expect(SampleWorkspace.detail(forIssueID: "missing") == nil)
    }
}

private func attachment(
    id: String = "att",
    sourceType: String?,
    url: String,
    metadata: IssueAttachment.Metadata = .init()
) -> IssueAttachment {
    IssueAttachment(
        id: id,
        title: "Attachment",
        subtitle: nil,
        url: URL(string: url) ?? URL(fileURLWithPath: "/"),
        sourceType: sourceType,
        metadata: metadata
    )
}

private func relation(
    _ type: String,
    _ direction: IssueRelation.Direction,
    identifier: String = "ARC-1"
) -> IssueRelation {
    IssueRelation(
        id: "\(type)-\(identifier)",
        type: type,
        direction: direction,
        issue: RelatedIssue(
            id: identifier,
            identifier: identifier,
            title: "Related",
            url: nil,
            stateName: "Todo",
            stateType: "unstarted",
            stateColor: "#E2E2E2"
        )
    )
}
