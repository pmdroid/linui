import Foundation
import LinearAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// The whole path on recorded finear data: finear's inbox and ENG-1's issue
/// detail → the prompt → a recorded agent reply → decoded suggestions →
/// apply through the inbox's own mutation calls.
@MainActor
struct TriageFixtureTests {
    private let mention = "10000000-0000-4000-8000-000000000152"
    private let assigned = "10000000-0000-4000-8000-000000000153"
    private let projectInvite = "10000000-0000-4000-8000-000000000154"
    private let readStatusChange = "10000000-0000-4000-8000-000000000155"

    private func harness() throws -> TriageHarness {
        let page = try InboxNotificationsDecoder.decode(linearFixture("inbox-finear.json"))
        let reply = try #require(String(bytes: agentFixture("triage-reply-finear.json"), encoding: .utf8))
        let harness = TriageHarness(items: page.items) { _ in reply }
        let issue = try IssueDetailFixture.engOne()
        harness.triage.issueDetails = { id in id == issue.id ? issue : nil }
        return harness
    }

    @Test func finearRowsCarryUpdatedAt() throws {
        let page = try InboxNotificationsDecoder.decode(linearFixture("inbox-finear.json"))
        let row = try #require(page.items.first { $0.id == mention })
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        #expect(row.updatedAt == formatter.date(from: "2026-10-12T00:00:02.000Z"))
        #expect(row.revision == row.updatedAt)
    }

    @Test func thePromptCarriesUnreadRowsWithIssueContext() async throws {
        let harness = try harness()
        await harness.start(viewer: "10000000-0000-4000-8000-000000000002")

        let prompts = await harness.backend.prompts
        #expect(prompts.count == 1)
        let prompt = try #require(prompts.first)
        let titles = prompt.context.map(\.title)
        // The read status change is not sent.
        let expected = [projectInvite, assigned, mention].map { "Notification \($0)" }
        #expect(titles == expected)
        #expect(!titles.contains("Notification \(readStatusChange)"))

        let body = try #require(prompt.context.first { $0.title == "Notification \(mention)" }?.body)
        let context = try JSONValue(data: Data(body.utf8))
        #expect(context["issue"] == "ENG-1")
        #expect(context["issueDetail"]?["priority"] == "High")
        #expect(context["issueDetail"]?["pullRequests"]?.arrayValue?.first?["number"] == 128)
        #expect(context["availableActions"] == [
            "archive",
            "snooze",
            "mark_read",
            "reply",
            "open_pr",
            "open_issue",
        ])
        #expect(context["message"]?["comment"]?.stringValue?.contains("review") == true)
    }

    @Test func decodesTheRecordedReply() async throws {
        let harness = try harness()
        await harness.start()

        let suggestion = try #require(harness.triage.suggestion(for: mention))
        #expect(suggestion.priority == .urgent)
        #expect(suggestion.summary == "Teammate asks you to review the login pull request on ENG-1.")
        // "escalate" and a snooze without a preset are ignored.
        #expect(suggestion.actions == [
            .reply(draft: "On it, I'll review #128 this afternoon."),
            .openPullRequest,
        ])

        // ENG-2 has no cached detail, so "open_pr" is dropped.
        #expect(harness.triage.suggestion(for: assigned)?.actions == [.archive, .snooze(.tomorrow)])
        // An unknown priority leaves the row without a suggestion.
        guard case .unavailable = harness.triage.state(for: projectInvite) else {
            Issue.record("Expected triage unavailable for the project invite")
            return
        }
        #expect(harness.triage.suggestionCount == 2)
        #expect(await harness.actions.calls.isEmpty)
    }

    @Test func applyingTheSuggestedArchiveCallsTheArchiveMutation() async throws {
        let harness = try harness()
        await harness.start()

        harness.triage.choose(.archive, for: assigned, replies: harness.replies) { _ in }
        #expect(await harness.actions.calls.isEmpty)
        await harness.triage.confirm()?.value
        #expect(await harness.actions.calls == [.archive(assigned)])
        #expect(harness.inbox.item(id: assigned) == nil)
    }

    @Test func applyingTheSuggestedReplyFillsTheThreadDraft() async throws {
        let harness = try harness()
        await harness.start()
        let target = ReplyTarget(
            issueID: "10000000-0000-4000-8000-000000000121",
            parentID: "10000000-0000-4000-8000-000000000131"
        )
        harness.triage.choose(
            .reply(draft: "On it, I'll review #128 this afternoon."),
            for: mention,
            replies: harness.replies
        ) { _ in }
        #expect(harness.replies.draft(for: target) == "On it, I'll review #128 this afternoon.")
        #expect(await harness.creator.sent.isEmpty)
    }
}

@MainActor
struct SampleTriageTests {
    @Test func theSampleWorkspaceIsTriagedOfflineWithoutWrites() async throws {
        let actions = RecordingInboxActions()
        let inbox = InboxController(items: SampleWorkspace.items, actions: actions)
        let triage = TriageCoordinator(
            inbox: inbox,
            backend: SampleTriageBackend(delay: .zero),
            agentName: "Sample agent",
            planner: TriagePlanner(batchSpacing: .zero),
            sleep: { _ in }
        )
        triage.issueDetails = { SampleWorkspace.details[$0] }
        triage.claim(viewerID: SampleWorkspace.viewer.id)
        await triage.waitUntilIdle()

        let mention = try #require(triage.suggestion(for: "n-arc-482-mention"))
        #expect(mention.priority == .urgent)
        #expect(mention.actions.contains { $0.kind == .reply })
        let unread = inbox.items.filter(\.isUnread)
        let triaged = unread.filter { triage.suggestion(for: $0.id) != nil }
        #expect(triaged.count == min(unread.count, TriagePlanner().maxPerRun))
        #expect(await actions.calls.isEmpty)
    }
}
