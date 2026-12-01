import Foundation
@testable import LinUICore
import Testing

struct NotificationKindTests {
    @Test func everyKnownTypeHasASpecificIconAndALabel() {
        for (type, event) in NotificationEvent.known {
            #expect(event.kind != .unknown, "\(type) resolves to the generic icon")
            #expect(!event.label.isEmpty, "\(type) has no label")
            #expect(!event.kind.symbolName.isEmpty)
            #expect(NotificationEvent.resolve(type: type) == event)
        }
    }

    @Test func everyKindHasAnIconAndFallbackLabel() {
        for kind in NotificationKind.allCases {
            #expect(!kind.symbolName.isEmpty)
            #expect(!kind.fallbackLabel.isEmpty)
        }
        #expect(Set(NotificationKind.allCases.map(\.symbolName)).count == NotificationKind.allCases.count)
    }

    @Test(arguments: [
        ("issueMention", NotificationKind.mention, "mentioned you"),
        ("issueNewComment", .comment, "commented"),
        ("issueAssignedToYou", .assigned, "assigned you"),
        ("issueUnassignedFromYou", .unassigned, "unassigned you"),
        ("issueStatusChanged", .statusChanged, "changed the status"),
        ("projectUpdateCreated", .projectUpdate, "posted a project update"),
        ("pullRequestReviewRequested", .reviewRequested, "requested your review"),
        ("documentMention", .mention, "mentioned you in a document"),
    ])
    func knownTypes(type: String, kind: NotificationKind, label: String) {
        let event = NotificationEvent.resolve(type: type)
        #expect(event.kind == kind)
        #expect(event.label == label)
    }

    @Test func unknownTypeUsesLinearsCategoryFirst() {
        let event = NotificationEvent.resolve(type: "issueSomethingNew", notificationCategory: "reactions")
        #expect(event.kind == .reaction)
        #expect(event.label == "reacted")
    }

    @Test func everyLinearCategoryHasAKind() {
        let categories = [
            "appsAndIntegrations", "assignments", "billing", "commentsAndReplies", "customers",
            "documentChanges", "feed", "loops", "mentions", "postsAndUpdates", "reactions",
            "reminders", "reviews", "statusChanges", "subscriptions", "system", "triage",
        ]
        #expect(Set(NotificationEvent.categoryKinds.keys) == Set(categories))
        for category in categories {
            let event = NotificationEvent.resolve(
                type: "issueNeverSeenBefore",
                notificationCategory: category
            )
            #expect(event.kind != .unknown, "\(category) has no icon")
            #expect(!event.label.isEmpty)
        }
    }

    @Test func unknownTypeFallsBackToWordsInTheType() {
        #expect(NotificationEvent.resolve(type: "issueCommentEdited").kind == .comment)
        #expect(NotificationEvent.resolve(type: "projectUnassignedLead").kind == .unassigned)
        #expect(NotificationEvent.resolve(type: "initiativeOwnerAssigned").kind == .assigned)
        #expect(NotificationEvent.resolve(type: "customer_need_due").kind == .due)
    }

    @Test func unknownCategoryAndTypeFallBackToTheEntity() {
        let event = NotificationEvent.resolve(
            type: "workspaceExportFinished",
            notificationCategory: "somethingElse",
            category: .system
        )
        #expect(event.kind == .system)
        #expect(event.label == "workspace export finished")

        let pullRequest = NotificationEvent.resolve(type: "pullRequestQueued", category: .pullRequest)
        #expect(pullRequest.kind == .pullRequest)
        #expect(pullRequest.label == "queued")
    }

    @Test func emptyTypeStillRenders() {
        let event = NotificationEvent.resolve(type: "")
        #expect(event.kind == .unknown)
        #expect(event.label == "sent a notification")
    }

    @Test func aCommentWithAParentIsAReply() {
        let event = NotificationEvent.resolve(type: "issueNewComment", hasParentComment: true)
        #expect(event.kind == .reply)
        #expect(event.label == "replied")
        // Mentions stay mentions even inside a thread.
        #expect(NotificationEvent.resolve(type: "issueCommentMention", hasParentComment: true)
            .kind == .mention)
    }

    @Test func reactionLabelCarriesTheEmoji() {
        let event = NotificationEvent.resolve(type: "issueCommentReaction", reactionEmoji: "🎉")
        #expect(event.label == "reacted 🎉 to your comment")
        #expect(NotificationEvent.resolve(type: "issueCommentReaction", reactionEmoji: " ").label
            == "reacted to your comment")
    }

    @Test func camelCaseWordsSplitIdentifiers() {
        #expect(NotificationEvent.camelCaseWords("issueSlaHighRisk") == ["issue", "sla", "high", "risk"])
        #expect(NotificationEvent.camelCaseWords("customer_need-due") == ["customer", "need", "due"])
        #expect(NotificationEvent.humanized("issue") == "issue")
        #expect(NotificationEvent.humanized("pullRequestQueued") == "queued")
    }
}
