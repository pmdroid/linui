import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// Agent runs for the Agent sessions panel: live transcripts, Stop, the
/// session list, Retry and steering, persistence and redaction (PAS-3089).
@MainActor
struct AgentRunLogTests {
    private let prompt = AgentPrompt(instructions: "Triage.", outputSchema: ["type": "object"])
    private let pullRequest = PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 1287)

    private func recordingLog(store: (any AgentRunStore)? = nil, keepsDiffs: Bool = false) -> AgentRunLog {
        let log = AgentRunLog(store: store)
        log.configure(isRecording: true, keepsDiffs: keepsDiffs)
        log.claim(userID: "user-1")
        return log
    }

    private func backend(_ agent: ScriptedAgent) -> ACPBackend {
        ACPBackend(kind: .codexACP, workingDirectory: "/tmp") { agent }
    }

    /// Holds `session/prompt` until the test emits the rest; a
    /// `session/cancel` ends it as cancelled.
    private static let held: ScriptedAgent.Script = { message, agent in
        switch message["method"]?.stringValue {
        case "session/prompt":
            agent.promptID = message["id"]
            return [ScriptedAgent.thought("Reading the diff."), ScriptedAgent.readToolCall]
        case "session/cancel":
            return [ScriptedAgent.result(agent.promptID, ["stopReason": "cancelled"])]
        default:
            return ScriptedAgent.standard(message, agent)
        }
    }

    // MARK: Streaming

    @Test func theTranscriptUpdatesWhileTheRunIsGoing() async throws {
        let log = recordingLog()
        let agent = ScriptedAgent(script: Self.held)
        let backend = backend(agent)
        let prompt = prompt
        let running = Task {
            await AgentRunLog.record(
                in: log,
                job: .guide(pullRequest),
                backend: backend,
                status: { $0 ? .done : .failed("no reply") },
                work: { backend in
                    let reply = try? await backend.startSession().prompt(prompt)
                    return reply != nil
                }
            )
        }
        defer { running.cancel() }
        try await waitForLiveTranscript(in: log)

        let run = try #require(log.runs.first)
        #expect(run.status == .running)
        #expect(run.title == "Guide · atlas-sync#1287")
        #expect(run.backend == .codexACP)
        #expect(log.runningCount == 1)
        guard case let .prompt(record) = run.transcript.entries.first else {
            Issue.record("Expected the prompt first, got \(run.transcript.entries)")
            return
        }
        #expect(record.instructions == "Triage.")
        #expect(record.asksForStructuredReply)
        #expect(run.transcript.entries.dropFirst() == [
            .thought("Reading the diff."),
            .toolCall(AgentToolCall(
                id: "call-1",
                title: "Read ConflictResolver.swift",
                kind: "read",
                status: .inProgress,
                locations: ["Sources/ConflictResolver.swift:12"]
            )),
        ])

        agent.emit([
            ScriptedAgent.readToolCallDone,
            ScriptedAgent.plan,
            ScriptedAgent.chunk(#"{"ok": true}"#),
            ScriptedAgent.result(agent.promptID, ["stopReason": "end_turn", "usage": ["inputTokens": 4200]]),
        ])
        #expect(await running.value)

        let done = try #require(log.runs.first)
        #expect(done.status == .done)
        #expect(done.endedAt != nil)
        #expect(log.runningCount == 0)
        #expect(done.transcript.plan?.count == 2)
        #expect(done.transcript.replyText == #"{"ok": true}"#)
        #expect(done.transcript.usage == AgentUsage(inputTokens: 4200))
        guard case let .toolCall(call) = done.transcript.entries[2] else {
            Issue.record("Expected the tool call in place")
            return
        }
        #expect(call.status == .completed)
        #expect(call.output == "64 lines")
    }

    @Test func aGuideRunKeepsReportingWhatItWrites() async throws {
        let log = recordingLog()
        let guide = try GuideFixtures.text("guide-sample-pr.json")
        let agent = ScriptedAgent { message, agent in
            guard message["method"]?.stringValue == "session/prompt" else {
                return ScriptedAgent.standard(message, agent)
            }
            let pieces = stride(from: 0, to: guide.count, by: 400).map { start -> JSONValue in
                let from = guide.index(guide.startIndex, offsetBy: start)
                let to = guide.index(from, offsetBy: 400, limitedBy: guide.endIndex) ?? guide.endIndex
                return ScriptedAgent.chunk(String(guide[from ..< to]))
            }
            return [ScriptedAgent.thought("Grouping files.")] + pieces
                + [ScriptedAgent.result(message["id"], ["stopReason": "end_turn"])]
        }
        let progress = Collected<GuideProgress>()
        let generator = GuideGenerator(
            settings: GuideFixtures.activeSettings,
            backend: backend(agent),
            runs: log
        )

        let result = try await generator.generate(GuideFixtures.sampleInput()) { progress.append($0) }

        guard case .ready = result else {
            Issue.record("Expected a Guide, got \(result)")
            return
        }
        #expect(progress.values.contains {
            if case .writing = $0 {
                true
            } else {
                false
            }
        })
        let run = try #require(log.runs.first)
        #expect(run.job.kind == .guide)
        #expect(run.status == .done)
        #expect(run.transcript.entries.contains(.thought("Grouping files.")))
        #expect(run.transcript.replyText == guide)
    }

    // MARK: Stop

    @Test func stopSendsSessionCancelAndTheGeneratorStops() async throws {
        let log = recordingLog()
        let agent = ScriptedAgent(script: Self.held)
        let generator = GuideGenerator(
            settings: GuideFixtures.activeSettings,
            backend: backend(agent),
            runs: log
        )
        let input = try GuideFixtures.sampleInput()
        let running = Task { await generator.generate(input) }
        defer { running.cancel() }
        try await waitForLiveTranscript(in: log)
        let id = try #require(log.runs.first?.id)

        log.cancel(id)

        #expect(await running.value == .failed(.agent(.cancelled)))
        #expect(log.run(id)?.status == .cancelled)
        #expect(log.run(id)?.transcript.entries.last == .notice("Stopped."))
        #expect(!agent.received(method: "session/cancel").isEmpty)
        // No correction prompt and no second session after Stop.
        #expect(agent.received(method: "session/prompt").count == 1)
        #expect(agent.received(method: "session/new").count == 1)
    }

    @Test func aStoppedRunStartsNoNewSession() async throws {
        let log = recordingLog()
        let recorder = try #require(log.begin(.triage(notifications: 3), backend: .codexACP))
        log.cancel(recorder.id)
        let recording = RecordingAgentBackend(base: backend(ScriptedAgent()), recorder: recorder)
        await #expect(throws: AgentError.cancelled) {
            _ = try await recording.startSession()
        }
    }

    // MARK: The list

    @Test func theListShowsEachRunsJobStatusDurationAndBackend() throws {
        let clock = RunClock(Date(timeIntervalSince1970: 1_800_000_000))
        let log = AgentRunLog(now: { clock.now })
        log.configure(isRecording: true, keepsDiffs: false)
        let triage = try #require(log.begin(.triage(notifications: 8), backend: .codexACP))
        clock.advance(6)
        log.finish(triage.id, status: .done)
        let suggestion = try #require(log.begin(.suggestion(pullRequest), backend: .codexACP))
        clock.advance(11)
        log.finish(suggestion.id, status: .failed("The agent timed out."))
        let guide = try #require(log.begin(.guide(pullRequest), backend: .codexACP))
        clock.advance(24)

        #expect(log.runs.map(\.title) == [
            "Guide · atlas-sync#1287",
            "Suggestion · atlas-sync#1287",
            "Triage · 8 notifications",
        ])
        #expect(log.runs.map(\.status.label) == ["Running", "Failed", "Done"])
        #expect(log.runs.map { AgentRun.durationLabel($0.duration(now: clock.now)) } == ["24s", "11s", "6s"])
        #expect(log.runs.allSatisfy { $0.backend.title == "Codex via ACP" })
        #expect(log.run(suggestion.id)?.transcript.entries.last == .notice("Failed: The agent timed out."))
        #expect(log.selectedRun?.id == guide.id)
        #expect(AgentRun.durationLabel(185) == "3m 05s")
        #expect(AgentJob.guide(pullRequest).url?
            .absoluteString == "https://github.com/northwind/atlas-sync/pull/1287")
    }

    @Test func retryAndSteeringGoToTheJobsOwnerAndSelectTheNextRun() throws {
        let log = recordingLog()
        let owner = FakeRunOwner()
        log.register(owner, for: AgentJob.guide(pullRequest).target)
        let first = try #require(log.begin(.guide(pullRequest), backend: .codexACP))
        let other = try #require(log.begin(.triage(notifications: 1), backend: .codexACP))
        log.selectedRunID = first.id

        #expect(log.canRetry(first.id))
        #expect(log.canSteer(first.id))
        #expect(!log.canRetry(other.id))
        log.steer(first.id, note: "  regroup tests separately ")
        #expect(owner.notes == ["regroup tests separately"])

        let next = try #require(log.begin(
            .guide(pullRequest),
            backend: .codexACP,
            note: "regroup tests separately"
        ))
        #expect(log.selectedRunID == next.id)
        #expect(log.run(next.id)?.transcript.entries == [.steering("regroup tests separately")])

        log.retry(first.id)
        #expect(owner.retries == 1)
    }

    // MARK: Privacy and persistence

    @Test func nothingIsRecordedWhileTheAgentIsOff() async {
        let store = InMemoryAgentRunStore()
        let log = AgentRunLog(store: store)
        log.claim(userID: "user-1")
        log.configure(isRecording: false, keepsDiffs: false)
        let agent = ScriptedAgent()
        let prompt = prompt

        let reply = await AgentRunLog.record(
            in: log,
            job: .triage(notifications: 1),
            backend: backend(agent),
            status: { _ in .done },
            work: { backend in try? await backend.startSession().prompt(prompt) }
        )

        #expect(reply != nil)
        #expect(log.begin(.triage(notifications: 1), backend: .codexACP) == nil)
        #expect(log.runs.isEmpty)
        #expect(store.load(userID: "user-1").isEmpty)
    }

    @Test func turningTheAgentOffClearsTheListAndOnBringsBackSavedRuns() throws {
        let store = InMemoryAgentRunStore()
        let log = recordingLog(store: store)
        let run = try #require(log.begin(.triage(notifications: 2), backend: .codexACP))
        log.finish(run.id, status: .done)

        log.configure(isRecording: false, keepsDiffs: false)
        #expect(log.runs.isEmpty)
        log.configure(isRecording: true, keepsDiffs: false)
        #expect(log.runs.map(\.id) == [run.id])
    }

    @Test func theLastRunsSurviveARelaunchWithDiffsRedacted() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentRunLogTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileAgentRunStore(directory: directory)
        let log = recordingLog(store: store)
        for index in 0 ..< AgentRunLog.savedLimit + 3 {
            let run = try #require(log.begin(.triage(notifications: index), backend: .codexACP))
            log.finish(run.id, status: .done)
        }
        let guide = try #require(log.begin(.guide(pullRequest), backend: .codexACP))
        log.append(.prompt(AgentPromptRecord(AgentPrompt(
            instructions: "Write a guide.",
            context: [AgentContextItem(title: "File Sources/A.swift", body: "@@ -1 +1 @@\n-old()\n+new()")]
        ))), in: guide.id)
        log.record(.message("Core change:\n```swift\nlet clock = VectorClock()\n```\nDone."), in: guide.id)
        log.record(.toolCall(AgentToolCall(
            id: "1",
            title: "Read A.swift",
            status: .completed,
            output: String(repeating: "let x = 1\n", count: 60)
        )), in: guide.id)
        log.finish(guide.id, status: .done)

        let relaunched = AgentRunLog(store: store)
        relaunched.configure(isRecording: true, keepsDiffs: false)
        relaunched.claim(userID: "user-1")

        #expect(relaunched.runs.count == AgentRunLog.savedLimit)
        let saved = try #require(relaunched.runs.first)
        #expect(saved.id == guide.id)
        #expect(saved.title == "Guide · atlas-sync#1287")
        guard case let .prompt(record) = saved.transcript.entries[0],
              case let .message(message) = saved.transcript.entries[1],
              case let .toolCall(call) = saved.transcript.entries[2]
        else {
            Issue.record("Unexpected entries \(saved.transcript.entries)")
            return
        }
        #expect(record.context == [AgentPromptRecord.Item(title: "File Sources/A.swift", body: "")])
        #expect(record.redactedCharacters == 25)
        #expect(message == "Core change:\n```\n[1 line of code redacted]\n```\nDone.")
        #expect(call.output == "let x = 1\n[591 characters redacted]")
        let file = try String(contentsOf: store.url(userID: "user-1"), encoding: .utf8)
        #expect(!file.contains("VectorClock"))
        #expect(!file.contains("new()"))
        // Another user doesn't see them.
        relaunched.claim(userID: "user-2")
        #expect(relaunched.runs.isEmpty)
    }

    @Test func keepDiffsSavesTheTranscriptAsIs() throws {
        let store = InMemoryAgentRunStore()
        let log = recordingLog(store: store, keepsDiffs: true)
        let run = try #require(log.begin(.guide(pullRequest), backend: .codexACP))
        log.record(.message("```\ncode\n```"), in: run.id)
        log.finish(run.id, status: .done)

        #expect(store.load(userID: "user-1").first?.transcript.entries == [.message("```\ncode\n```")])
    }

    @Test func aRunSavedWhileRunningReadsAsStopped() {
        let run = AgentRun(job: .triage(notifications: 1), backend: .codexACP, startedAt: Date())
        let log = recordingLog(store: InMemoryAgentRunStore(["user-2": [run]]))
        log.claim(userID: "user-2")
        #expect(log.runs.map(\.status) == [.cancelled])
    }

    @Test func diffHunksAreRedactedButProseStays() {
        let text = """
        Here is the change:
        diff --git a/A.swift b/A.swift
        --- a/A.swift
        +++ b/A.swift
        @@ -1,2 +1,2 @@
        -old()
        +new()
         same()
        - a list item stays
        That's all.
        """
        #expect(AgentLogRedaction.redactCode(text) == """
        Here is the change:
        [8 lines of diff redacted]
        That's all.
        """)
        #expect(AgentLogRedaction.redactCode("- one\n- two") == "- one\n- two")
    }

    @Test func steeringNotesGoLastInGuideAndSuggestionPrompts() throws {
        var input = try GuideFixtures.sampleInput()
        input.steering = "regroup tests separately"
        let guidePrompt = GuidePrompt.prompt(for: input)
        #expect(guidePrompt.context.last?.title == "Reviewer's note")
        #expect(guidePrompt.context.last?.body.hasSuffix("regroup tests separately") == true)
        let plain = try GuidePrompt.prompt(for: GuideFixtures.sampleInput())
        #expect(plain.context.last?.title != "Reviewer's note")

        let suggestion = ReviewSuggestionPrompt.prompt(for: ReviewSuggestionInput(
            diff: input.diff,
            steering: "make the review shorter"
        ))
        #expect(suggestion.context.last?.body.hasSuffix("make the review shorter") == true)
    }
}

@MainActor
private final class FakeRunOwner: AgentRunHandling {
    var retries = 0
    var notes: [String] = []

    func retryAgentRun() {
        retries += 1
    }

    var acceptsAgentSteering: Bool {
        true
    }

    func steerAgentRun(_ note: String) {
        notes.append(note)
    }
}

private final class RunClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) {
        current = start
    }

    var now: Date {
        lock.withLock { current }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

@MainActor
private func waitForLiveTranscript(in log: AgentRunLog) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while log.runs.first?.transcript.entries.count != 3, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    try #require(log.runs.first?.transcript.entries.count == 3, "Expected the prompt, thought and tool call")
}
