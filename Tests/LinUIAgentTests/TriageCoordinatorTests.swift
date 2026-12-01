import Foundation
import LinearAPI
@testable import LinUIAgent
import LinUICore
import Testing

@MainActor
struct TriageCoordinatorTests {
    // MARK: Batching and skipping

    @Test func fiftyRowsAreSevenPromptsOverOneSession() async {
        let items = (0 ..< 50).map { triageItem("\($0)", minutesAgo: $0) }
        let harness = TriageHarness(items: items, planner: TriagePlanner(maxPerRun: 50, batchSpacing: .zero))
        await harness.start()

        let prompts = await harness.backend.prompts
        #expect(await harness.backend.sessionCount == 1)
        #expect(prompts.count == 7)
        #expect(prompts.allSatisfy { $0.context.count <= 8 })
        #expect(harness.triage.suggestionCount == 50)
        #expect(harness.triage.status == .idle)
    }

    @Test func rowsAlreadyTriagedAtTheSameUpdatedAtAreSkipped() async {
        let harness = TriageHarness(items: [triageItem("a"), triageItem("b", minutesAgo: 1)])
        await harness.start()
        #expect(await harness.backend.prompts.count == 1)

        // The same poll again: nothing new to send.
        harness.inbox.applyPoll([triageItem("a"), triageItem("b", minutesAgo: 1)])
        harness.triage.inboxDidChange()
        await harness.triage.waitUntilIdle()
        #expect(await harness.backend.prompts.count == 1)

        // b changed in Linear (new updatedAt): only b goes again.
        harness.inbox.applyPoll([triageItem("a"), triageItem("b", minutesAgo: 1, updatedMinutes: 3)])
        harness.triage.inboxDidChange()
        await harness.triage.waitUntilIdle()
        let prompts = await harness.backend.prompts
        #expect(prompts.count == 2)
        #expect(prompts.last?.context.map { $0.title } == ["Notification b"])
    }

    @Test func mutedRowsAreNeverSent() async {
        let rule = InboxRule(name: "Mute OPS", conditions: InboxRuleConditions(
            teams: [InboxRuleReference(id: "team-OPS", name: "Ops")]
        ))
        let harness = TriageHarness(
            items: [triageItem("mine"), triageItem("ops", teamKey: "OPS")],
            rules: [rule]
        )
        await harness.start()
        let titles = await harness.backend.prompts.flatMap { $0.context.map(\.title) }
        #expect(titles == ["Notification mine"])
        #expect(harness.triage.state(for: "ops") == nil)
    }

    @Test func nothingRunsBeforeTheViewerIsKnownOrWithoutABackend() async {
        let harness = TriageHarness(items: [triageItem("a")])
        harness.triage.inboxDidChange()
        await harness.triage.waitUntilIdle()
        #expect(await harness.backend.prompts.isEmpty)

        harness.triage.setBackend(nil, agentName: "Off")
        harness.triage.claim(viewerID: "viewer")
        await harness.triage.waitUntilIdle()
        #expect(await harness.backend.prompts.isEmpty)
        #expect(!harness.triage.isEnabled)
        #expect(harness.triage.state(for: "a") == nil)
    }

    // MARK: No automatic writes

    @Test func theBackendsAnswerAloneWritesNothing() async throws {
        let harness = TriageHarness(items: (0 ..< 5).map { triageItem("\($0)", minutesAgo: $0) })
        await harness.start()

        for id in ["0", "1", "2", "3", "4"] {
            let suggestion = try #require(harness.triage.suggestion(for: id))
            #expect(suggestion.actions.contains(.archive))
            #expect(suggestion.actions.contains(.assignToMe))
        }
        // Give any stray task a chance to run.
        try await Task.sleep(for: .milliseconds(50))
        #expect(await harness.actions.calls.isEmpty)
        #expect(await harness.assigner.assigned.isEmpty)
        #expect(await harness.creator.sent.isEmpty)
        #expect(harness.inbox.items.count == 5)
        #expect(harness.inbox.items.allSatisfy { $0.isUnread })
    }

    // MARK: Applying

    @Test func archiveWaitsForConfirmationThenUsesTheInboxArchive() async {
        let harness = TriageHarness(items: [triageItem("a")])
        await harness.start()

        let step = harness.triage.choose(.archive, for: "a", replies: harness.replies, open: { _ in })
        guard case let .needsConfirmation(confirmation) = step else {
            Issue.record("Archive should ask first, got \(step)")
            return
        }
        #expect(confirmation.removesRow)
        #expect(harness.triage.confirmation == confirmation)
        #expect(await harness.actions.calls.isEmpty)

        await harness.triage.confirm()?.value
        #expect(await harness.actions.calls == [.archive("a")])
        #expect(harness.inbox.item(id: "a") == nil)
        #expect(harness.triage.confirmation == nil)
    }

    @Test func theConfirmationTheDialogShowedIsTheOneApplied() async {
        let harness = TriageHarness(items: [triageItem("a")])
        await harness.start()
        let step = harness.triage.choose(.markRead, for: "a", replies: harness.replies) { _ in }
        guard case let .needsConfirmation(shown) = step else {
            Issue.record("Mark read should ask first")
            return
        }
        // A dialog may report "dismissed" before its button action runs.
        harness.triage.cancelConfirmation()
        await harness.triage.confirm(shown)?.value
        #expect(await harness.actions.calls == [.setRead(true, "a")])
    }

    @Test func cancellingOrDismissingLeavesTheRowUntouched() async throws {
        let harness = TriageHarness(items: [triageItem("a")])
        await harness.start()

        harness.triage.choose(.archive, for: "a", replies: harness.replies, open: { _ in })
        harness.triage.cancelConfirmation()
        #expect(harness.triage.confirm() == nil)

        harness.triage.dismiss("a")
        #expect(harness.triage.suggestion(for: "a") == nil)
        try await Task.sleep(for: .milliseconds(20))
        #expect(await harness.actions.calls.isEmpty)
        #expect(harness.inbox.item(id: "a")?.isUnread == true)

        // A dismissed revision isn't sent to the agent again.
        harness.triage.inboxDidChange()
        await harness.triage.waitUntilIdle()
        #expect(await harness.backend.prompts.count == 1)
    }

    @Test func snoozeMarkReadAndAssignGoThroughTheirOwnCalls() async {
        let harness = TriageHarness(items: [triageItem("a"), triageItem("b", minutesAgo: 1)])
        await harness.start()

        harness.triage.choose(.markRead, for: "a", replies: harness.replies, open: { _ in })
        await harness.triage.confirm()?.value
        harness.triage.choose(.assignToMe, for: "a", replies: harness.replies, open: { _ in })
        await harness.triage.confirm()?.value
        harness.triage.choose(.snooze(.tomorrow), for: "b", replies: harness.replies, open: { _ in })
        await harness.triage.confirm()?.value

        let calls = await harness.actions.calls
        #expect(calls.first == .setRead(true, "a"))
        #expect(calls.count == 2)
        if case let .snooze(id, until) = calls.last {
            #expect(id == "b")
            #expect(until == SnoozePreset.tomorrow.date(from: triageEpoch))
        } else {
            Issue.record("Expected a snooze, got \(calls)")
        }
        #expect(await harness.assigner.assigned == ["issue-a": "viewer"])
        #expect(harness.triage.notice == "Assigned ENG-a to you.")
        // Applied actions leave the suggestion.
        let left = harness.triage.suggestion(for: "a")?.actions ?? []
        #expect(!left.contains(.markRead) && !left.contains(.assignToMe))
    }

    @Test func aReplySuggestionFillsTheComposerAndSendsNothing() async throws {
        let harness = TriageHarness(items: [triageItem("a")])
        await harness.start()
        let target = try #require(harness.inbox.item(id: "a")?.replyTarget)

        let step = harness.triage
            .choose(.reply(draft: "Will do."), for: "a", replies: harness.replies) { _ in }
        #expect(step == .filledReply(target))
        #expect(harness.replies.draft(for: target) == "Will do.")
        #expect(harness.triage.confirmation == nil)

        // Text the user typed stays; the draft goes after it, once.
        harness.replies.setDraft("Hi Maya,", for: target)
        harness.triage.choose(.reply(draft: "Will do."), for: "a", replies: harness.replies) { _ in }
        harness.triage.choose(.reply(draft: "Will do."), for: "a", replies: harness.replies) { _ in }
        #expect(harness.replies.draft(for: target) == "Hi Maya,\n\nWill do.")

        try await Task.sleep(for: .milliseconds(20))
        #expect(await harness.creator.sent.isEmpty)
        #expect(await harness.actions.calls.isEmpty)

        // Only the user's own send posts it.
        #expect(await harness.replies.send(target))
        #expect(await harness.creator.sent.map { $0.body } == ["Hi Maya,\n\nWill do."])
    }

    @Test func openActionsOpenLinearAndGitHubPagesWithoutConfirmation() async throws {
        let issue = try IssueDetailFixture.engOne()
        let harness = TriageHarness(items: [triageItem("a")])
        harness.triage.issueDetails = { _ in issue }
        await harness.start()
        var opened: [URL] = []
        harness.triage.choose(.openPullRequest, for: "a", replies: harness.replies) { opened.append($0) }
        harness.triage.choose(.openIssue, for: "a", replies: harness.replies) { opened.append($0) }
        #expect(opened.map { $0.absoluteString } ==
            ["https://github.com/acme/linui/pull/128", "https://linear.app/issue/ENG-1"])
        #expect(harness.triage.confirmation == nil)
    }

    // MARK: Failures

    @Test func aFailingBackendIsQuietAndBacksOff() async {
        let harness = TriageHarness(items: [triageItem("a")]) { _ in
            throw AgentError.unavailable("Codex isn't installed.")
        }
        await harness.start()

        #expect(harness.triage.status == .failed(message: "Codex isn't installed."))
        #expect(harness.triage.state(for: "a") == .unavailable("Codex isn't installed."))
        #expect(harness.inbox.items.count == 1)

        #expect(await harness.backend.prompts.count == 1)

        // Inside the backoff a new poll doesn't retry.
        harness.triage.inboxDidChange()
        await harness.triage.waitUntilIdle()
        #expect(await harness.backend.prompts.count == 1)

        // Retry tries again at once.
        harness.triage.retry()
        await harness.triage.waitUntilIdle()
        #expect(await harness.backend.prompts.count == 2)
        #expect(harness.triage.state(for: "a") == .unavailable("Codex isn't installed."))
    }

    @Test func aReplyThatIsNotJSONMarksTheRowsUnavailable() async {
        let harness = TriageHarness(items: [triageItem("a")]) { _ in "Looks fine to me." }
        await harness.start()
        guard case .unavailable = harness.triage.state(for: "a") else {
            Issue
                .record(
                    "Expected triage unavailable, got \(String(describing: harness.triage.state(for: "a")))"
                )
            return
        }
        #expect(await harness.actions.calls.isEmpty)
    }
}

enum IssueDetailFixture {
    /// finear's reply to `IssueDetailQuery` for ENG-1, which links pull request #128.
    static func engOne() throws -> IssueDetail {
        try IssueDetailDecoder.decode(agentFixture("issue-finear.json"))
    }
}

/// PAS-3086: rows of a muted project stay listed but get no suggestion.
@MainActor
struct TriageMutedProjectTests {
    @Test func silencedRowsAreNeverSentOrCounted() async {
        let rule = InboxRule(name: "Mute OPS", action: .silence, conditions: InboxRuleConditions(
            teams: [InboxRuleReference(id: "team-OPS", name: "Ops")]
        ))
        let harness = TriageHarness(
            items: [triageItem("mine"), triageItem("ops", teamKey: "OPS")],
            rules: [rule]
        )
        await harness.start()
        let titles = await harness.backend.prompts.flatMap { $0.context.map(\.title) }
        #expect(titles == ["Notification mine"])
        #expect(harness.triage.suggestion(for: "ops") == nil)
        #expect(harness.triage.suggestionCount == 1)
        #expect(harness.inbox.visibleItems.contains { $0.id == "ops" })
    }
}
