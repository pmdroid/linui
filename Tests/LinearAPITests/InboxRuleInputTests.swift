import Foundation
import LinearAPI
import LinUICore
import Testing

/// What the inbox rules read from Linear's inbox: the issue's team and
/// labels, bot actors, and review-request rows.
struct InboxRuleInputTests {
    /// Recorded from pmdroid/finear with `LinearInboxClient.inboxQuery`.
    @Test func finearRowsCarryTeamAndLabels() throws {
        let page = try InboxNotificationsDecoder.decode(fixture("inbox-finear.json"))
        let mention = try #require(page.items.last)
        #expect(mention.teamID == "10000000-0000-4000-8000-000000000003")
        #expect(mention.teamKey == "ENG")
        #expect(mention.teamName == "Engineering")
        #expect(mention.issueLabels == [IssueLabel(name: "Review", color: "#EB5757")])
        #expect(mention.actorIsBot == false)

        let status = try #require(page.items.first)
        #expect(status.type == "issueStatusChanged")
        #expect(status.issueLabels == [])
        let project = try #require(page.items.first { $0.category == .project })
        #expect(project.teamID == nil)
        #expect(project.issueLabels == nil)
    }

    /// Linear's review-request rows in the shape docs/review-requests.md
    /// recorded from live introspection. Nothing in them says whether a team
    /// was asked, so the built-in rule keeps them visible.
    @Test func linearReviewRequestsStayVisibleUnderTheBuiltInRule() throws {
        let items = try InboxNotificationsDecoder.decode(fixture("inbox-review-requests.json")).items
        let person = try #require(items.first { $0.id == "n-review-person" })
        let rerequest = try #require(items.first { $0.id == "n-review-rerequest" })
        #expect(person.kind == .reviewRequested)
        #expect(rerequest.kind == .reviewRequested)
        #expect(rerequest.actorIsBot == true)
        #expect(rerequest.actor.id == "bot-github")
        #expect(InboxRuleSubject(item: person).reviewRoute == .unknown)

        #expect(InboxRuleEngine.evaluate(items, rules: InboxRule.defaults) == .none)
        #expect(InboxRuleEngine.visible(items, rules: InboxRule.defaults).count == 3)
    }

    /// The issue's example: hide `issueStatusChanged` from one actor in one
    /// project, with the built-in rule turned off.
    @Test func aUserRuleHidesStatusChangesFromOneActorInOneProject() throws {
        let items = try InboxNotificationsDecoder.decode(fixture("inbox-review-requests.json")).items
        var builtIn = InboxRule.teamReviewRequests
        builtIn.isEnabled = false
        let rule = InboxRule(
            name: "Maya's status changes in Inbox",
            conditions: InboxRuleConditions(
                notificationTypes: ["issueStatusChanged"],
                projects: [InboxRuleReference(id: "project-inbox", name: "Inbox")],
                actors: [InboxRuleReference(id: "user-maya", name: "Maya Chen")]
            )
        )
        let outcome = InboxRuleEngine.evaluate(items, rules: [builtIn, rule])
        #expect(outcome.muted == ["n-status": rule.id])

        let byTeam = InboxRule(
            name: "Engineering bots",
            conditions: InboxRuleConditions(
                teams: [InboxRuleReference(id: "team-eng", name: "Engineering")],
                labels: ["review"]
            )
        )
        #expect(InboxRuleEngine.evaluate(items, rules: [byTeam]).hiddenIDs == ["n-status"])
        let bots = InboxRule(name: "Bots", conditions: InboxRuleConditions(botActorsOnly: true))
        #expect(InboxRuleEngine.evaluate(items, rules: [bots]).hiddenIDs == ["n-review-rerequest"])
    }
}
