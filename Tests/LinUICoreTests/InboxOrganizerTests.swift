import Foundation
@testable import LinUICore
import Testing

struct InboxOrganizerTests {
    @Test func issueWithAProjectLandsInThatProject() throws {
        let outline = InboxOrganizer.outline(for: [
            item(id: "a", category: .issue, projectID: "atlas", projectName: "Atlas Sync"),
        ])
        #expect(outline.projects.map(\.name) == ["Atlas Sync"])
        #expect(try #require(outline.projects.first).items.map(\.id) == ["a"])
        #expect(outline.noProject == nil)
        #expect(outline.reviews == nil)
        #expect(outline.other == nil)
    }

    @Test func issueWithoutAProjectLandsInNoProject() throws {
        let outline = InboxOrganizer.outline(for: [
            item(id: "orphan", category: .issue),
        ])
        #expect(outline.projects.isEmpty)
        #expect(try #require(outline.noProject).items.map(\.id) == ["orphan"])
    }

    @Test func pullRequestLandsInReviewsEvenWhenItNamesAProject() throws {
        let outline = InboxOrganizer.outline(for: [
            item(
                id: "pr",
                category: .pullRequest,
                projectID: "atlas",
                projectName: "Atlas Sync",
                pullRequestID: "pr-1"
            ),
        ])
        #expect(outline.projects.isEmpty)
        #expect(try #require(outline.reviews).items.map(\.id) == ["pr"])
    }

    @Test func documentInitiativeSystemAndUnknownLandInOther() throws {
        let categories: [InboxCategory] = [.document, .initiative, .system, .unknown]
        let items = categories.enumerated().map { index, category in
            item(id: "other-\(index)", category: category)
        }
        let outline = InboxOrganizer.outline(for: items)
        #expect(try #require(outline.other).items.map(\.id) == ["other-0", "other-1", "other-2", "other-3"])
    }

    @Test func projectNotificationWithoutAnIDLandsInOther() throws {
        let outline = InboxOrganizer.outline(for: [
            item(id: "loose", category: .project),
        ])
        #expect(try #require(outline.other).items.map(\.id) == ["loose"])
    }

    @Test func emptyProjectNameFallsBackToProject() throws {
        let outline = InboxOrganizer.outline(for: [
            item(id: "a", category: .issue, projectID: "p1", projectName: ""),
        ])
        #expect(try #require(outline.projects.first).name == "Project")
    }

    @Test func emptyBucketsAreOmittedAndAllIsKept() {
        let outline = InboxOrganizer.outline(for: [])
        #expect(outline.all.items.isEmpty)
        #expect(outline.all.unreadCount == 0)
        #expect(outline.projects.isEmpty)
        #expect(outline.noProject == nil)
        #expect(outline.reviews == nil)
        #expect(outline.other == nil)
    }

    @Test func unreadCountIgnoresReadItemsButTheBucketKeepsThem() {
        let outline = InboxOrganizer.outline(for: [
            item(id: "new", category: .issue, projectID: "p", projectName: "P", minutesAgo: 5),
            item(id: "seen", category: .issue, projectID: "p", projectName: "P", minutesAgo: 10, read: true),
        ])
        let project = outline.projects.first
        #expect(project?.items.map(\.id) == ["new", "seen"])
        #expect(project?.unreadCount == 1)
        #expect(outline.all.unreadCount == 1)
    }

    @Test func projectsAreOrderedByLatestActivityThenName() {
        let sameTime = Date(timeIntervalSince1970: 1_700_000_000)
        let outline = InboxOrganizer.outline(for: [
            item(
                id: "old",
                category: .issue,
                createdAt: sameTime.addingTimeInterval(-100),
                projectID: "z",
                projectName: "Zulu"
            ),
            item(id: "beta", category: .issue, createdAt: sameTime, projectID: "b", projectName: "Beta"),
            item(id: "alpha", category: .issue, createdAt: sameTime, projectID: "a", projectName: "Alpha"),
        ])
        #expect(outline.projects.map(\.name) == ["Alpha", "Beta", "Zulu"])
    }

    @Test func itemsWithinABucketAreNewestFirst() {
        let outline = InboxOrganizer.outline(for: [
            item(id: "older", category: .issue, projectID: "p", projectName: "P", minutesAgo: 30),
            item(id: "newer", category: .issue, projectID: "p", projectName: "P", minutesAgo: 5),
        ])
        #expect(outline.bucket(id: .project("p"))?.items.map(\.id) == ["newer", "older"])
        #expect(outline.bucket(id: .all)?.items.map(\.id) == ["newer", "older"])
    }
}

struct InboxEventLabelTests {
    @Test func knownTypesUseAStableLabel() {
        #expect(item(id: "m", type: "issueMention").eventLabel == "mentioned you")
        #expect(item(id: "c", type: "issueComment").eventLabel == "commented")
        #expect(item(id: "r", type: "issueReviewRequested").eventLabel == "requested your review")
        #expect(item(id: "p", type: "pullRequestReviewRequested").eventLabel == "requested your review")
        #expect(item(id: "e", type: "issueEmojiReaction").eventLabel == "reacted to the issue")
    }

    @Test func unknownTypesKeepLinearsWords() {
        #expect(item(id: "x", type: "issueQuantumEntangled").eventLabel == "quantum entangled")
        #expect(item(id: "x", type: "issueQuantumEntangled").kind == .unknown)
    }

    @Test func summaryStartsWithTheActor() {
        #expect(item(id: "m", type: "issueMention").summary == "Maya Chen mentioned you")
    }

    @Test func snippetIsOnePlainLine() {
        var row = item(id: "s")
        row.message = NotificationMessage(comment: MessageBody(body: "**Heads up**\n\n- one\n- `two`"))
        #expect(row.snippet == "Heads up one two")
        row.message = NotificationMessage()
        #expect(row.snippet.isEmpty)
    }
}

struct SampleWorkspaceTests {
    @Test func placeholderInboxMatchesTheSidebarCounts() {
        let outline = InboxOrganizer.outline(for: SampleWorkspace.items)
        let atlas = outline.projects.first { $0.name == "Atlas Sync" }

        #expect(Set(SampleWorkspace.items.map(\.id)).count == SampleWorkspace.items.count)
        #expect(outline.all.unreadCount == 21)
        #expect(outline.projects.map(\.name) == [
            "Atlas Sync",
            "Billing v2",
            "Mobile Onboarding",
            "Search Revamp",
        ])
        #expect(atlas?.unreadCount == 4)
        #expect(atlas?.items.first?.issueIdentifier == "ARC-482")
        #expect(outline.noProject?.unreadCount == 4)
        #expect(outline.reviews?.unreadCount == 2)
        #expect(outline.other?.unreadCount == 1)
        #expect(SampleWorkspace.details["issue-arc-482"]?.identifier == "ARC-482")
        #expect(SampleWorkspace.viewerName == "Pascal M.")
        #expect(Person(id: "viewer", displayName: SampleWorkspace.viewerName, avatarURL: nil)
            .initials == "PM")
    }

    @Test func sampleInboxShowsEveryMessageShape() throws {
        let items = SampleWorkspace.items
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })

        let mention = try #require(byID["n-arc-482-mention"])
        let blocks = try MarkdownDocument(parsing: #require(mention.message.comment?.body)).blocks
        #expect(blocks.contains {
            if case .list = $0 {
                true
            } else {
                false
            }
        })
        #expect(blocks.contains {
            if case .code = $0 {
                true
            } else {
                false
            }
        })

        #expect(byID["n-arc-477"]?.kind == .reply)
        #expect(byID["n-arc-477"]?.message.parentComment != nil)
        #expect(byID["n-arc-466"]?.eventLabel == "reacted 👍 to your comment")
        #expect(byID["n-atlas-week-48"]?.message.projectUpdate != nil)
        #expect(byID["n-atlas-week-48-comment"]?.message.comment != nil)
        #expect(byID["n-arc-455"]?.kind == .sla)
        #expect(byID["n-doc-export"]?.eventLabel == "workspace export finished")
        #expect(items.allSatisfy { !$0.eventLabel.isEmpty })
    }
}

private func item(
    id: String,
    type: String = "issueComment",
    category: InboxCategory = .issue,
    createdAt: Date? = nil,
    projectID: String? = nil,
    projectName: String? = nil,
    pullRequestID: String? = nil,
    minutesAgo: Int = 0,
    read: Bool = false
) -> InboxItem {
    let created = createdAt ?? Date(timeIntervalSince1970: 1_700_000_000 - TimeInterval(minutesAgo * 60))
    return InboxItem(
        id: id,
        type: type,
        category: category,
        readAt: read ? created : nil,
        createdAt: created,
        actor: Person(id: "actor", displayName: "Maya Chen", avatarURL: nil),
        title: "Title \(id)",
        message: NotificationMessage(comment: MessageBody(body: "Snippet")),
        projectID: projectID,
        projectName: projectName,
        pullRequestID: pullRequestID
    )
}
