import Foundation
@testable import LinUICore
import Testing

/// The built-in rule from PAS-3046 on GitHub Reviews rows: a pull request
/// in `review-requested:@me` and in `user-review-requested:@me` asked me
/// directly; one only in the first asked only a team.
struct BuiltInTeamReviewRuleTests {
    private let rules = InboxRule.defaults

    @Test func directRequestStaysVisible() {
        let result = filter(requested: [1], direct: [1])
        #expect(result.visible.reviewRequested.map(\.pullRequest.key) == [reviewKey(1)])
        #expect(result.visible.reviewRequested.first?.route == .direct)
        #expect(result.muted.isEmpty)
    }

    @Test func teamOnlyRequestIsMuted() {
        let result = filter(requested: [1], direct: [])
        #expect(result.visible.reviewRequested.isEmpty)
        #expect(result.muted.map(\.route) == [.teamOnly])
        #expect(result.visible.unreadCount == 0)
    }

    /// GitHub lists a pull request that asks me and my team in both
    /// searches, so it is `.direct`, never `.teamOnly`.
    @Test func directAndTeamTogetherStayVisible() {
        let result = filter(requested: [1, 2], direct: [1])
        #expect(result.visible.reviewRequested.map(\.pullRequest.key) == [reviewKey(1)])
        #expect(result.muted.map(\.pullRequest.key) == [reviewKey(2)])
    }

    @Test func unknownClassificationStaysVisible() {
        let result = filter(requested: [1, 2], direct: nil)
        #expect(result.visible.reviewRequested.count == 2)
        #expect(result.visible.reviewRequested.allSatisfy { $0.route == .unknown })
        #expect(result.muted.isEmpty)
    }

    @Test func authoredRowsAreNeverFiltered() {
        let queue = ReviewQueueBuilder.queue(
            reviewRequested: [],
            authored: [reviewPull(9, updated: 1)],
            links: [],
            notifications: [],
            seen: ReviewSeenMarks(),
            directReviewRequested: []
        )
        let result = InboxRuleEngine.filter(queue, rules: rules)
        #expect(result.visible.authored.count == 1)
        #expect(result.visible.authored.first?.route == .unknown)
    }

    @Test func turningTheRuleOffShowsTeamRequests() {
        var rule = InboxRule.teamReviewRequests
        rule.isEnabled = false
        let result = filter(requested: [1], direct: [], rules: [rule])
        #expect(result.visible.reviewRequested.count == 1)
    }

    /// Linear's inbox can't tell team requests apart (docs/review-requests.md,
    /// rule 3), so its review-request rows are `.unknown` and stay.
    @Test func linearReviewRequestRowsStayVisible() {
        let row = item(
            id: "pr",
            type: "pullRequestReviewRequested",
            category: .pullRequest,
            pullRequestID: "p1"
        )
        #expect(row.kind == .reviewRequested)
        #expect(InboxRuleSubject(item: row).reviewRoute == .unknown)
        #expect(InboxRuleEngine.evaluate([row], rules: rules) == .none)
    }

    @Test func classifierNeedsTheDirectSearch() {
        #expect(ReviewRequestClassifier.route(for: reviewKey(1), direct: nil) == .unknown)
        #expect(ReviewRequestClassifier.route(for: reviewKey(1), direct: [reviewKey(1)]) == .direct)
        #expect(ReviewRequestClassifier.route(for: reviewKey(1), direct: [reviewKey(2)]) == .teamOnly)
    }

    @Test func sampleWorkspaceHidesItsTeamRequest() {
        let result = InboxRuleEngine.filter(SampleWorkspace.reviewQueue(), rules: rules)
        #expect(result.muted.map(\.pullRequest.key.number) == [1290])
        #expect(result.visible.reviewRequested.map(\.pullRequest.key.number).sorted() == [442, 1287])
    }

    private func filter(
        requested: [Int],
        direct: [Int]?,
        rules: [InboxRule]? = nil
    ) -> ReviewQueueFilterResult {
        let queue = ReviewQueueBuilder.queue(
            reviewRequested: requested.map { reviewPull($0, updated: $0) },
            authored: [],
            links: [],
            notifications: [],
            seen: ReviewSeenMarks(),
            directReviewRequested: direct.map { Set($0.map { reviewKey($0) }) }
        )
        return InboxRuleEngine.filter(queue, rules: rules ?? self.rules)
    }
}

struct InboxRuleMatchingTests {
    /// The example from PAS-3047: hide `issueStatusChanged` from actor X in project Y.
    private let statusFromMayaInAtlas = InboxRule(
        name: "Maya's status changes in Atlas",
        conditions: InboxRuleConditions(
            notificationTypes: ["issueStatusChanged"],
            projects: [InboxRuleReference(id: "atlas", name: "Atlas")],
            actors: [InboxRuleReference(id: "actor", name: "Maya Chen")]
        )
    )

    @Test func customRuleNeedsEveryCondition() {
        let match = item(id: "1", type: "issueStatusChanged", projectID: "atlas")
        let otherType = item(id: "2", type: "issueNewComment", projectID: "atlas")
        let otherProject = item(id: "3", type: "issueStatusChanged", projectID: "billing")
        var otherActor = item(id: "4", type: "issueStatusChanged", projectID: "atlas")
        otherActor.actor = Person(id: "sam", displayName: "Sam", avatarURL: nil)

        let outcome = InboxRuleEngine.evaluate(
            [match, otherType, otherProject, otherActor],
            rules: [statusFromMayaInAtlas]
        )
        #expect(outcome.muted == ["1": statusFromMayaInAtlas.id])
        #expect(outcome.archived.isEmpty)
    }

    @Test func theFirstEnabledMatchingRuleDecides() {
        let archive = InboxRule(
            id: "archive",
            name: "Archive status",
            action: .archive,
            conditions: InboxRuleConditions(kinds: [.statusChanged])
        )
        let row = item(id: "1", type: "issueStatusChanged", projectID: "atlas")
        let muteFirst = InboxRuleEngine.evaluate([row], rules: [statusFromMayaInAtlas, archive])
        #expect(muteFirst.muted["1"] == statusFromMayaInAtlas.id)
        let archiveFirst = InboxRuleEngine.evaluate([row], rules: [archive, statusFromMayaInAtlas])
        #expect(archiveFirst.archived["1"] == "archive")

        var off = statusFromMayaInAtlas
        off.isEnabled = false
        #expect(InboxRuleEngine.evaluate([row], rules: [off, archive]).archived["1"] == "archive")
    }

    @Test func emptyRulesMatchNothing() {
        let rule = InboxRule(name: "Empty", conditions: InboxRuleConditions())
        #expect(rule.conditions.isEmpty)
        #expect(InboxRuleEngine.visible([item(id: "1")], rules: [rule]).count == 1)
    }

    @Test func labelsMatchWithoutCaseAndFailOpenWhenNotLoaded() {
        let rule = InboxRule(name: "Chores", conditions: InboxRuleConditions(labels: ["chore"]))
        var labeled = item(id: "1")
        labeled.issueLabels = [IssueLabel(name: "Chore", color: "#fff")]
        var other = item(id: "2")
        other.issueLabels = [IssueLabel(name: "Bug", color: "#f00")]
        let unloaded = item(id: "3")
        let hidden = InboxRuleEngine.evaluate([labeled, other, unloaded], rules: [rule]).hiddenIDs
        #expect(hidden == ["1"])
    }

    @Test func teamsAndBotsMatch() {
        let teamRule = InboxRule(
            name: "Platform team",
            conditions: InboxRuleConditions(teams: [InboxRuleReference(id: "team-plat", name: "Platform")])
        )
        var platform = item(id: "1")
        platform.teamID = "team-plat"
        #expect(InboxRuleEngine.evaluate([platform, item(id: "2")], rules: [teamRule]).hiddenIDs == ["1"])

        let botRule = InboxRule(name: "Bots", conditions: InboxRuleConditions(botActorsOnly: true))
        var bot = item(id: "3")
        bot.actorIsBot = true
        #expect(InboxRuleEngine.evaluate([bot, item(id: "4")], rules: [botRule]).hiddenIDs == ["3"])

        let row = ReviewRow(
            pullRequest: ReviewPullRequest(
                key: reviewKey(5),
                title: "Bump",
                author: Person(id: "dependabot[bot]", displayName: "dependabot[bot]", avatarURL: nil),
                createdAt: reviewDate(0),
                updatedAt: reviewDate(1)
            ),
            tab: .reviewRequested
        )
        #expect(InboxRuleSubject(row: row).actorIsBot)
        let queue = ReviewQueue(reviewRequested: [row], authored: [])
        #expect(InboxRuleEngine.filter(queue, rules: [botRule]).muted.count == 1)
    }

    @Test func reviewRowsMatchLinkedProjectsAndPullRequestLabels() {
        var pull = reviewPull(1, updated: 1)
        pull.labels = [IssueLabel(name: "deps", color: "#000")]
        let row = ReviewRow(
            pullRequest: pull,
            tab: .reviewRequested,
            linkedIssues: [LinkedIssue(id: "i", identifier: "ARC-1", title: "T", projectID: "atlas")]
        )
        let subject = InboxRuleSubject(row: row)
        #expect(subject.projectIDs == ["atlas"])
        #expect(subject.labels == ["deps"])
        #expect(subject.kind == .reviewRequested)
        #expect(subject.notificationType == nil)
        // A rule on a Linear type never matches a GitHub row.
        let byType = InboxRuleConditions(notificationTypes: ["pullRequestReviewRequested"])
        #expect(!byType.matches(subject))
    }

    @Test func rulesSurviveUnknownValuesFromNewerBuilds() throws {
        let json = #"""
        {"id":"r1","name":"Future","action":"snooze","conditions":{
          "kinds":["statusChanged","hologram"],"reviewRoute":"viaBots","labels":["x"],"later":true}}
        """#
        let rule = try JSONDecoder().decode(InboxRule.self, from: Data(json.utf8))
        #expect(rule.action == .mute)
        #expect(rule.isEnabled)
        #expect(rule.conditions.kinds == [.statusChanged])
        #expect(rule.conditions.reviewRoute == nil)
        #expect(rule.conditions.labels == ["x"])

        let encoded = try JSONEncoder().encode(InboxRule.teamReviewRequests)
        #expect(try JSONDecoder().decode(InboxRule.self, from: encoded) == InboxRule.teamReviewRequests)
    }

    @Test func summariesReadAsOneLine() {
        #expect(statusFromMayaInAtlas.conditions.summary == "issueStatusChanged · from Maya Chen · in Atlas")
        #expect(InboxRule.teamReviewRequests.conditions.summary == "Review requests · asked only my team")
        #expect(InboxRuleConditions().summary == "No conditions, matches nothing")
    }

    @Test func catalogOffersWhatTheInboxHas() {
        var row = item(id: "1", type: "issueStatusChanged", projectID: "atlas", projectName: "Atlas")
        row.teamID = "t1"
        row.teamName = "Platform"
        row.issueLabels = [IssueLabel(name: "Bug", color: "#f00")]
        let future = item(id: "2", type: "issueTeleported")
        let catalog = InboxRuleCatalog(items: [row, future, row], including: statusFromMayaInAtlas)
        #expect(catalog.notificationTypes.contains("issueStatusChanged"))
        #expect(catalog.notificationTypes.contains("issueTeleported"))
        #expect(catalog.notificationTypes.contains("pullRequestReviewRequested"))
        #expect(catalog.projects == [InboxRuleReference(id: "atlas", name: "Atlas")])
        #expect(catalog.teams == [InboxRuleReference(id: "t1", name: "Platform")])
        #expect(catalog.actors == [InboxRuleReference(id: "actor", name: "Maya Chen")])
        #expect(catalog.labels == ["Bug"])
    }
}
