@_spi(Internal) import Apollo
import ApolloAPI
import Foundation
import LinearGraphQL
import Testing

// inbox.json, issue-detail.json and update-notification.json are responses recorded from Finear
// (github.com/pmdroid/finear @ 18f6e6a), a local server that executes Linear's schema, for the
// exact documents in Sources/LinearGraphQL/Generated. inbox-other-types.json is hand-written to
// cover notification types Finear does not seed.

struct InboxQueryDecodingTests {
    @Test func decodesTheRecordedInboxIntoTypedModels() async throws {
        let data = try await LinearSchema.InboxQuery.Data(data: fixtureObject("inbox.json"))
        let connection = data.inboxNotifications
        #expect(!connection.pageInfo.hasNextPage)
        #expect(connection.pageInfo.endCursor != nil)
        // inboxNotifications groups related activity and leaves out snoozed and archived rows.
        #expect(connection.nodes.count == 4)

        let notifications = connection.nodes.map(\.fragments.inboxNotification)
        let mention = try #require(notifications.first { $0.id == "10000000-0000-4000-8000-000000000152" })
        #expect(mention.type == "issueCommentMention")
        #expect(mention.category == .case(.mentions))
        #expect(mention.readAt == nil)
        #expect(mention.createdAt == "2026-10-12T00:00:02.000Z")
        #expect(mention.actor?.fragments.userSummary.displayName == "Teammate")
        #expect(mention.asProjectNotification == nil)
        let issueMention = try #require(mention.asIssueNotification)
        #expect(issueMention.issue.identifier == "ENG-1")
        #expect(issueMention.issue.priority == 2)
        #expect(issueMention.issue.priorityLabel == "High")
        #expect(issueMention.issue.project?.name == "Inbox")
        #expect(issueMention.issue.team.key == "ENG")
        #expect(issueMention.comment?.body == "I'll review https://github.com/acme/linui/pull/128 today.")
        // The mention is a reply, so a reply from LinUI goes to the thread's top-level comment.
        #expect(issueMention.comment?.parent?.id == "10000000-0000-4000-8000-000000000131")

        let noProject = try #require(notifications
            .first { $0.asIssueNotification?.issue.identifier == "ENG-2" })
        #expect(noProject.category == .case(.assignments))
        #expect(noProject.asIssueNotification?.issue.project == nil)
        #expect(noProject.asIssueNotification?.comment == nil)

        let projectNotification = try #require(notifications.first { $0.asProjectNotification != nil })
        #expect(projectNotification.asProjectNotification?.project.name == "Mobile")
        #expect(projectNotification.asIssueNotification == nil)

        let read = try #require(notifications.first { $0.asIssueNotification?.issue.identifier == "ENG-3" })
        #expect(read.readAt == "2026-10-12T00:00:05.000Z")
        #expect(read.snoozedUntilAt == nil)
    }

    @Test func eachNotificationTypeGetsItsOwnTypeCase() async throws {
        let data = try await LinearSchema.InboxQuery.Data(data: fixtureObject("inbox-other-types.json"))
        #expect(data.inboxNotifications.pageInfo.endCursor == "cursor-2")
        let notifications = data.inboxNotifications.nodes.map(\.fragments.inboxNotification)
        #expect(notifications.count == 5)

        let pullRequest = try #require(notifications.first { $0.id == "n-pr" })
        #expect(pullRequest.asPullRequestNotification?.pullRequestId == "pr-1287")
        #expect(pullRequest.actor == nil)
        #expect(pullRequest.botActor?.name == "GitHub")
        #expect(pullRequest.category == .case(.reviews))

        let document = try #require(notifications.first { $0.id == "n-doc" })
        #expect(document.asDocumentNotification?.documentId == "doc-1")
        #expect(document.externalUserActor?.name == "Slack guest")

        let initiative = try #require(notifications.first { $0.id == "n-initiative" })
        #expect(initiative.asInitiativeNotification?.initiative?.name == "Offline first")
        #expect(initiative.asInitiativeNotification?.initiativeUpdate?.body == "On track.")

        // A concrete type without a type case still decodes with the interface fields.
        let customer = try #require(notifications.first { $0.id == "n-customer" })
        #expect(customer.type == "customerNeedCreated")
        #expect(customer.asIssueNotification == nil)
        #expect(customer.asPullRequestNotification == nil)

        // Enum values added to the schema later decode as unknown instead of failing the page.
        let future = try #require(notifications.first { $0.id == "n-future-category" })
        #expect(future.category == .unknown("someCategoryAddedLater"))
        #expect(future.asIssueNotification?.issue.identifier == "ENG-9")
    }

    @Test func decodesTheRecordedIssueDetail() async throws {
        let data = try await LinearSchema.IssueDetailQuery.Data(data: fixtureObject("issue-detail.json"))
        let issue = data.issue
        #expect(issue.identifier == "ENG-1")
        #expect(issue.priorityLabel == "High")
        #expect(issue.state.type == "started")
        #expect(issue.assignee?.fragments.userSummary.displayName == "Human 1")
        #expect(issue.labels.nodes.map(\.name) == ["Review"])
        #expect(issue.project?.name == "Inbox")
        #expect(issue.comments.nodes.count == 2)
        #expect(issue.comments.nodes[1].parent?.id == "10000000-0000-4000-8000-000000000131")
        #expect(issue.comments.nodes[0].user?.fragments.userSummary.displayName == "Teammate")
    }
}

func fixtureData(_ name: String, file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
        .appendingPathComponent(name)
    return try Data(contentsOf: url)
}

/// The `data` member of a recorded GraphQL response.
func fixtureObject(_ name: String, file: String = #filePath) throws -> JSONObject {
    let response: JSONObject = try JSONSerializationFormat.deserialize(data: fixtureData(name, file: file))
    return try #require(response["data"] as? JSONObject)
}
