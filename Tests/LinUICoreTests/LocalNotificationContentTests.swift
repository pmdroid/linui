import Foundation
@testable import LinUICore
import Testing

struct LocalNotificationContentTests {
    @Test(arguments: [
        ("mentions", "issueComment", AlertCategory.mentions),
        ("assignments", "issueComment", .assignments),
        ("reviews", "issueComment", .reviews),
        ("commentsAndReplies", "issueMention", .comments),
        ("statusChanges", "issueComment", .statusChanges),
        ("reactions", "issueMention", .other),
    ])
    func reasonWinsOverType(reason: String, type: String, expected: AlertCategory) {
        #expect(AlertCategory.classify(item(type: type, notificationCategory: reason)) == expected)
    }

    @Test(arguments: [
        ("issueMention", AlertCategory.mentions),
        ("issueCommentMention", .mentions),
        ("documentMention", .mentions),
        ("issueAssignedToYou", .assignments),
        ("issueUnassignedFromYou", .assignments),
        ("issueReviewRequested", .reviews),
        ("pullRequestReviewRequested", .reviews),
        ("pullRequestApproved", .reviews),
        ("pullRequestChangesRequested", .reviews),
        ("issueComment", .comments),
        ("issueNewComment", .comments),
        ("documentNewComment", .comments),
        ("issueStatusChanged", .statusChanges),
        ("issueCommentReaction", .other),
        ("issueDue", .other),
        ("projectUpdateCreated", .other),
    ])
    func typeDecidesWhenTheReasonIsMissingOrUnknown(type: String, expected: AlertCategory) {
        #expect(AlertCategory.classify(item(type: type)) == expected)
        // An entity name in the reason slot (older fixtures send "issue") is not a reason.
        #expect(AlertCategory.classify(item(type: type, notificationCategory: "issue")) == expected)
    }

    @Test func everyNotificationKindHasACategory() {
        let mapped = Set(NotificationKind.allCases.map(AlertCategory.category(for:)))
        #expect(mapped == Set(AlertCategory.allCases))
    }

    @Test func preferencesRoundTripAndIgnoreUnknownCategories() throws {
        var preferences = NotificationPreferences.standard
        preferences.setCategory(.statusChanges, enabled: false)
        let data = try JSONEncoder().encode(preferences)
        #expect(try JSONDecoder().decode(NotificationPreferences.self, from: data) == preferences)

        let future = Data(#"{"isEnabled":false,"disabledCategories":["reviews","holograms"]}"#.utf8)
        let decoded = try JSONDecoder().decode(NotificationPreferences.self, from: future)
        #expect(decoded == NotificationPreferences(isEnabled: false, disabledCategories: [.reviews]))
    }

    @Test func contentNamesTheIssueAndActor() {
        var row = item(type: "issueNewComment")
        row.issueIdentifier = "ARC-482"
        row.projectID = "p-atlas"
        row.message = NotificationMessage(comment: MessageBody(body: "First line\n\n  second line  "))
        let content = LocalNotificationContent(item: row)
        #expect(content.identifier == "n1")
        #expect(content.itemID == "n1")
        #expect(content.title == "ARC-482 Sync conflicts")
        #expect(content.subtitle == "Maya Chen commented")
        #expect(content.body == "First line second line")
        #expect(content.threadIdentifier == "p-atlas")
        #expect(content.category == .comments)
    }

    @Test func longBodiesAreClipped() {
        let body = LocalNotificationContent.clipped(String(repeating: "a", count: 500))
        #expect(body.count == LocalNotificationContent.bodyLimit)
        #expect(body.hasSuffix("…"))
    }

    @Test func summaryHasNoItem() {
        let summary = LocalNotificationContent.summary(count: 3)
        #expect(summary.itemID == nil)
        #expect(summary.title == "3 more new notifications")
    }

    @Test func actionsMapToOpenOrMarkRead() {
        typealias Action = LocalNotificationAction
        #expect(Action(actionIdentifier: Action.defaultIdentifier, itemID: "n1") == .open(itemID: "n1"))
        #expect(Action(actionIdentifier: Action.openIdentifier, itemID: "n1") == .open(itemID: "n1"))
        #expect(Action(actionIdentifier: Action.markReadIdentifier, itemID: "n1") == .markRead(itemID: "n1"))
        #expect(Action(actionIdentifier: Action.markReadIdentifier, itemID: nil) == .dismiss)
        #expect(Action(actionIdentifier: Action.dismissIdentifier, itemID: "n1") == .dismiss)
        #expect(Action(actionIdentifier: Action.defaultIdentifier, itemID: nil) == .open(itemID: nil))
    }

    @Test func deepLinksRoundTrip() throws {
        let url = InboxDeepLink.url(itemID: "a1b2-c3")
        #expect(url.absoluteString == "linui://inbox/a1b2-c3")
        #expect(InboxDeepLink.target(from: url) == .item("a1b2-c3"))
        #expect(InboxDeepLink.target(from: InboxDeepLink.url(itemID: nil)) == .inbox)
        #expect(try InboxDeepLink.target(from: #require(URL(string: "https://linear.app/inbox/x"))) == nil)
    }

    @Test func outlineFindsTheMostSpecificBucket() {
        var inProject = item(type: "issueComment")
        inProject.projectID = "p-atlas"
        inProject.projectName = "Atlas"
        var review = item(type: "pullRequestReviewRequested")
        review.id = "n2"
        review.category = .pullRequest
        let outline = InboxOrganizer.outline(for: [inProject, review])
        #expect(outline.bucketID(containing: "n1") == .project("p-atlas"))
        #expect(outline.bucketID(containing: "n2") == .reviews)
        #expect(outline.bucketID(containing: "gone") == nil)
    }

    private func item(type: String, notificationCategory: String? = nil) -> InboxItem {
        InboxItem(
            id: "n1",
            type: type,
            category: .issue,
            notificationCategory: notificationCategory,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            actor: Person(id: "u", displayName: "Maya Chen", avatarURL: nil),
            title: "Sync conflicts"
        )
    }
}
