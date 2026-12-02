import Foundation
import LinUICore
import Testing

struct InboxGroupingTests {
    @Test func priorityUsesLinearOrderAndOmitsEmptySections() {
        let sections = InboxGrouping.priority.sections([
            item("system", category: .system),
            item("project-update", category: .project),
            item("low", priority: 4),
            item("urgent", priority: 1),
            item("medium", priority: 3),
            item("explicit-none", priority: 0),
            item("unknown-priority", priority: 99),
            item("unlinked", category: .pullRequest),
        ])

        #expect(sections.map(\.id) == [
            .issuePriority(1), .issuePriority(3), .issuePriority(4), .issuePriority(0), .pullRequests,
        ])
        #expect(sections[3].rows.map(\.id) == [
            "explicit-none",
            "project-update",
            "system",
            "unknown-priority",
        ])
        #expect(sections.last?.rows.map(\.id) == ["unlinked"])
        #expect(InboxGrouping.priority.sections([]).isEmpty)
    }

    @Test func reviewRequestsUseTheirLinkedIssuePriority() {
        let key = PullRequestKey(owner: "acme", repo: "linui", number: 42)
        var linked = item("linked", category: .pullRequest)
        linked.url = key.url
        let issue = LinkedIssue(id: "issue", identifier: "ENG-1", title: "Issue", priority: 2)
        let unlinked = item("opaque", category: .pullRequest)
        let sections = InboxGrouping.priority.sections([linked, unlinked], linkedIssues: [key: issue])

        #expect(sections.map(\.id) == [.issuePriority(2), .pullRequests])
        #expect(sections.first?.rows.map(\.id) == ["linked"])
        var issueReview = item("issue-review", priority: 3)
        issueReview.type = "issuePullRequestReviewRequested"
        #expect(InboxGrouping.priority.key(for: issueReview) == .issuePriority(3))

        var noPriority = issue
        noPriority.priority = nil
        #expect(InboxGrouping.priority.key(for: linked, linkedIssue: noPriority) == .issuePriority(0))
    }

    @Test func unreadFirstThenNewestThenID() {
        let read = item("read", priority: 2, seconds: 900, read: true)
        let sections = InboxGrouping.priority.sections([
            read,
            item("late-b", priority: 2, seconds: 100),
            item("early", priority: 2, seconds: 50),
            item("late-a", priority: 2, seconds: 100),
        ])

        #expect(sections.first?.rows.map(\.id) == ["late-a", "late-b", "early", "read"])
    }

    @Test func bucketAndUnreadFilterApplyBeforeGrouping() throws {
        let unread = item("unread", project: "first", priority: 4)
        let read = item("read", project: "first", priority: 2, seconds: 100, read: true)
        let other = item("other", project: "second", priority: 1)
        let outline = InboxOrganizer.outline(for: [unread, read, other])
        let bucket = try #require(outline.bucket(id: .project("first")))
        let unreadSections = InboxGrouping.priority.sections(InboxFilter.unread.apply(to: bucket.items))

        #expect(unreadSections.map(\.id) == [.issuePriority(4)])
        #expect(unreadSections.first?.rows.map(\.id) == ["unread"])
        #expect(InboxGrouping.priority.sections(InboxFilter.all.apply(to: bucket.items)).map(\.id) == [
            .issuePriority(2), .issuePriority(4),
        ])
        #expect(InboxGrouping.none.sections(bucket.items).first?.rows.map(\.id) == ["read", "unread"])
        #expect(Set(InboxGrouping.project.sections(outline.all.items).map(\.id)) == [
            .project("first"), .project("second"),
        ])
    }

    @Test func typeUsesTheNotificationReason() {
        var mention = item("mention")
        mention.notificationCategory = "mentions"
        let review = item("review", category: .pullRequest)
        #expect(InboxGrouping.type.sections([review, mention]).map(\.id) == [
            .type(.mentions),
            .type(.reviews),
        ])
    }

    @Test func olderCachedRowsDecodeWithNoPriority() throws {
        let data = try JSONEncoder().encode(item("legacy", priority: 1))
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "priority")
        let restored = try JSONDecoder().decode(
            InboxItem.self,
            from: JSONSerialization.data(withJSONObject: json)
        )

        #expect(restored.priority == nil)
        #expect(restored.priorityLabel == nil)
        #expect(InboxGrouping.priority.key(for: restored) == .issuePriority(0))
    }

    private func item(
        _ id: String,
        category: InboxCategory = .issue,
        project: String? = nil,
        priority: Int? = nil,
        seconds: TimeInterval = 0,
        read: Bool = false
    ) -> InboxItem {
        let date = Date(timeIntervalSince1970: seconds)
        return InboxItem(
            id: id,
            type: category == .pullRequest ? "pullRequestReviewRequested" : "issueComment",
            category: category,
            readAt: read ? date : nil,
            createdAt: date,
            actor: Person(id: "actor", displayName: "Actor", avatarURL: nil),
            title: id,
            issueID: category == .issue ? "issue-\(id)" : nil,
            priority: priority,
            projectID: project
        )
    }
}
