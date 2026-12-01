import Foundation
@testable import LinUICore
import Testing

/// Every concrete `Notification` type in Linear's schema, and the sidebar
/// bucket its rows land in.
struct NotificationBucketTests {
    enum Expected: Equatable, Sendable {
        case project
        case noProject
        case reviews
        case other
    }

    static let schemaTypes: [(typename: String, category: InboxCategory)] = [
        ("IssueNotification", .issue),
        ("ProjectNotification", .project),
        ("PullRequestNotification", .pullRequest),
        ("DocumentNotification", .document),
        ("InitiativeNotification", .initiative),
        ("AgentSessionNotification", .system),
        ("CustomerNeedNotification", .system),
        ("CustomerNotification", .system),
        ("OauthClientApprovalNotification", .system),
        ("PostNotification", .system),
        ("ProductAnnouncementNotification", .system),
        ("UsageAlertNotification", .system),
        ("WelcomeMessageNotification", .system),
        ("WorkflowDefinitionNotification", .system),
        ("WorkspaceAnnouncementNotification", .system),
    ]

    @Test(arguments: schemaTypes.map(\.typename))
    func everySchemaTypeHasACategory(typename: String) throws {
        let expected = try #require(Self.schemaTypes.first { $0.typename == typename }).category
        #expect(InboxCategory(typename: typename) == expected)
    }

    @Test func unlistedTypenameIsUnknown() {
        #expect(InboxCategory(typename: "BrandNewNotification") == .unknown)
        #expect(InboxCategory(typename: "") == .unknown)
        #expect(InboxCategory(typename: "issue") == .unknown)
    }

    struct Case: Sendable, CustomTestStringConvertible {
        var typename: String
        var projectID: String?
        var expected: Expected

        init(_ typename: String, project projectID: String?, expected: Expected) {
            self.typename = typename
            self.projectID = projectID
            self.expected = expected
        }

        var testDescription: String {
            "\(typename), project \(projectID ?? "nil")"
        }
    }

    static let cases: [Case] = [
        Case("IssueNotification", project: "p", expected: .project),
        Case("IssueNotification", project: nil, expected: .noProject),
        Case("IssueNotification", project: "", expected: .noProject),
        Case("ProjectNotification", project: "p", expected: .project),
        Case("ProjectNotification", project: nil, expected: .other),
        Case("PullRequestNotification", project: "p", expected: .reviews),
        Case("PullRequestNotification", project: nil, expected: .reviews),
        Case("DocumentNotification", project: nil, expected: .other),
        Case("DocumentNotification", project: "p", expected: .other),
        Case("InitiativeNotification", project: nil, expected: .other),
        Case("AgentSessionNotification", project: "p", expected: .other),
        Case("CustomerNeedNotification", project: nil, expected: .other),
        Case("CustomerNotification", project: nil, expected: .other),
        Case("OauthClientApprovalNotification", project: nil, expected: .other),
        Case("PostNotification", project: nil, expected: .other),
        Case("ProductAnnouncementNotification", project: nil, expected: .other),
        Case("UsageAlertNotification", project: nil, expected: .other),
        Case("WelcomeMessageNotification", project: nil, expected: .other),
        Case("WorkflowDefinitionNotification", project: nil, expected: .other),
        Case("WorkspaceAnnouncementNotification", project: nil, expected: .other),
        Case("SomethingNewNotification", project: nil, expected: .other),
    ]

    @Test(arguments: cases)
    func typenameAndProjectDecideTheBucket(_ testCase: Case) {
        let row = item(
            id: "row",
            category: InboxCategory(typename: testCase.typename),
            projectID: testCase.projectID,
            projectName: testCase.projectID.map { "Project \($0)" }
        )
        let outline = InboxOrganizer.outline(for: [row])
        let actual: [Expected] = [
            outline.projects.isEmpty ? nil : Expected.project,
            outline.noProject == nil ? nil : .noProject,
            outline.reviews == nil ? nil : .reviews,
            outline.other == nil ? nil : .other,
        ].compactMap(\.self)

        #expect(actual == [testCase.expected])
        #expect(outline.all.items.map(\.id) == ["row"])
    }

    @Test func issueAndProjectRowsForTheSameProjectShareOneBucket() throws {
        let outline = InboxOrganizer.outline(for: [
            item(id: "issue", category: .issue, projectID: "p", projectName: "Atlas", minutesAgo: 1),
            item(id: "update", category: .project, projectID: "p", projectName: "Atlas", minutesAgo: 2),
        ])
        #expect(outline.projects.count == 1)
        #expect(try #require(outline.projects.first).items.map(\.id) == ["issue", "update"])
    }
}

/// The sidebar badge, the list header, and the list rows all come from the
/// same bucket, and every row is in exactly one bucket besides All.
struct UnreadCountTests {
    let rows: [InboxItem] = [
        item(id: "a1", projectID: "a", projectName: "A", minutesAgo: 1),
        item(id: "a2", projectID: "a", projectName: "A", minutesAgo: 2, read: true),
        item(id: "b1", category: .project, projectID: "b", projectName: "B", minutesAgo: 3),
        item(id: "np", minutesAgo: 4),
        item(id: "np-read", minutesAgo: 5, read: true),
        item(id: "pr", category: .pullRequest, pullRequestID: "pr-1", minutesAgo: 6),
        item(id: "doc", category: .document, minutesAgo: 7, read: true),
        item(id: "sys", category: .system, minutesAgo: 8),
    ]

    @Test func eachBucketCountsTheUnreadRowsItLists() {
        let outline = InboxOrganizer.outline(for: rows)
        let buckets = [outline.all] + outline.projects + [outline.noProject, outline.reviews, outline.other]
            .compactMap(\.self)
        for bucket in buckets {
            #expect(bucket.unreadCount == bucket.items.filter(\.isUnread).count)
        }
        #expect(outline.bucket(id: .project("a"))?.unreadCount == 1)
        #expect(outline.bucket(id: .project("b"))?.unreadCount == 1)
        #expect(outline.noProject?.unreadCount == 1)
        #expect(outline.reviews?.unreadCount == 1)
        #expect(outline.other?.unreadCount == 1)
        #expect(outline.all.unreadCount == 5)
    }

    @Test func bucketsPartitionAll() {
        let outline = InboxOrganizer.outline(for: rows)
        let grouped = (outline.projects + [outline.noProject, outline.reviews, outline.other]
            .compactMap(\.self))
            .flatMap(\.items)
            .map(\.id)
        #expect(grouped.count == rows.count)
        #expect(Set(grouped) == Set(outline.all.items.map(\.id)))
        let unreadOutsideAll = (outline.projects + [outline.noProject, outline.reviews, outline.other]
            .compactMap(\.self)).map(\.unreadCount).reduce(0, +)
        #expect(unreadOutsideAll == outline.all.unreadCount)
    }

    @Test func bucketWithOnlyReadRowsStaysVisibleWithZeroUnread() {
        let outline = InboxOrganizer.outline(for: [item(id: "old", category: .document, read: true)])
        #expect(outline.other?.items.map(\.id) == ["old"])
        #expect(outline.other?.unreadCount == 0)
    }
}

struct ProjectAppearanceTests {
    @Test func projectBucketCarriesColorAndIcon() throws {
        let outline = InboxOrganizer.outline(for: [
            item(id: "a", projectID: "p", projectName: "Atlas", projectColor: "#5e6ad2", projectIcon: "🚀"),
        ])
        let project = try #require(outline.projects.first)
        #expect(project.glyph == .emoji("🚀", colorHex: "#5E6AD2"))
        #expect(project.glyph?.colorHex == "#5E6AD2")
        #expect(outline.all.glyph == nil)
    }

    @Test func newestRowDecidesNameColorAndIcon() throws {
        let outline = InboxOrganizer.outline(for: [
            item(id: "old", projectID: "p", projectName: "Old", projectColor: "#000000", minutesAgo: 30),
            item(id: "new", projectID: "p", projectName: "New", projectColor: "#FFFFFF", minutesAgo: 1),
        ])
        let project = try #require(outline.projects.first)
        #expect(project.name == "New")
        #expect(project.glyph == .swatch(colorHex: "#FFFFFF"))
    }

    @Test func missingColorOnTheNewestRowFallsBackToAnOlderOne() throws {
        let outline = InboxOrganizer.outline(for: [
            item(id: "old", projectID: "p", projectName: "P", projectColor: "#123456", minutesAgo: 30),
            item(id: "new", projectID: "p", projectName: "P", minutesAgo: 1),
        ])
        #expect(try #require(outline.projects.first).glyph == .swatch(colorHex: "#123456"))
    }

    @Test func namedIconBecomesASwatch() {
        #expect(ProjectGlyph(icon: "Rocket", color: "#F2994A") == .swatch(colorHex: "#F2994A"))
        #expect(ProjectGlyph(icon: nil, color: nil) == .swatch(colorHex: nil))
    }

    @Test func emojiIconsAreRecognised() {
        #expect(ProjectGlyph(icon: "📱", color: nil) == .emoji("📱", colorHex: nil))
        #expect(ProjectGlyph(icon: "🛰️", color: nil) == .emoji("🛰️", colorHex: nil))
        #expect(ProjectGlyph(icon: "👩🏽‍💻", color: nil) == .emoji("👩🏽‍💻", colorHex: nil))
        #expect(ProjectGlyph(icon: "🇩🇪", color: nil) == .emoji("🇩🇪", colorHex: nil))
        #expect(ProjectGlyph(icon: " ☀️ ", color: nil) == .emoji("☀️", colorHex: nil))
    }

    @Test func digitsAndPlainTextAreNotEmoji() {
        #expect(ProjectGlyph(icon: "1", color: nil) == .swatch(colorHex: nil))
        #expect(ProjectGlyph(icon: "#", color: nil) == .swatch(colorHex: nil))
        #expect(ProjectGlyph(icon: "☀", color: nil) == .swatch(colorHex: nil))
        #expect(ProjectGlyph(icon: "AB", color: nil) == .swatch(colorHex: nil))
        #expect(ProjectGlyph(icon: "", color: nil) == .swatch(colorHex: nil))
    }

    @Test func colorIsNormalised() {
        #expect(ProjectGlyph.normalizedHex("#bec2c8") == "#BEC2C8")
        #expect(ProjectGlyph.normalizedHex("bec2c8") == "#BEC2C8")
        #expect(ProjectGlyph.normalizedHex(" #bec2c8 ") == "#BEC2C8")
        #expect(ProjectGlyph.normalizedHex("#fff") == nil)
        #expect(ProjectGlyph.normalizedHex("#GGGGGG") == nil)
        #expect(ProjectGlyph.normalizedHex(nil) == nil)
    }

    @Test func projectsWithTheSameNameAndTimeStayInAStableOrder() {
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        let rows = [
            item(id: "x", createdAt: time, projectID: "p2", projectName: "Same"),
            item(id: "y", createdAt: time, projectID: "p1", projectName: "Same"),
        ]
        let first = InboxOrganizer.outline(for: rows).projects.map(\.id)
        let reversed = InboxOrganizer.outline(for: rows.reversed()).projects.map(\.id)
        #expect(first == [.project("p1"), .project("p2")])
        #expect(first == reversed)
    }
}
