import Foundation
import GitHubAPI
@testable import LinUIAgent
import Testing

/// Answers prompts in turn from a list, repeating the last answer.
private final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: [String]

    init(_ answers: [String]) {
        remaining = answers
    }

    func next() -> String {
        lock.withLock {
            remaining.count > 1 ? remaining.removeFirst() : remaining.first ?? ""
        }
    }
}

struct GuideGeneratorTests {
    private func backend(_ answers: [String]) -> FakeBackend {
        let queue = Answers(answers)
        return FakeBackend { _ in queue.next() }
    }

    // MARK: Generating

    @Test func aValidReplyBecomesAGuideCoveringEveryFile() async throws {
        let input = try GuideFixtures.sampleInput()
        let backend = try backend([GuideFixtures.text("guide-sample-pr.json")])
        let log = ProgressLog()
        let generator = GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend)

        let result = await generator.generate(input) { log.record($0) }

        guard case let .ready(guide) = result else {
            Issue.record("Expected a Guide, got \(result)")
            return
        }
        #expect(Set(guide.paths) == Set(input.files.map(\.file.filename)))
        #expect(guide.paths.count == input.files.count)
        #expect(guide.sections.first?.kind == .core)
        let prompts = await backend.prompts
        #expect(prompts.count == 1)
        #expect(prompts.first?.outputSchema == GuideSchema.outputSchema)
        #expect(prompts.first?.instructions == GuidePrompt.instructions)
        #expect(log.all == [.startingAgent, .waitingForAgent(part: 1, of: 1, attempt: 1), .validating])
    }

    @Test func anInvalidReplyGetsOneCorrectionThenSucceeds() async throws {
        let input = try GuideFixtures.sampleInput()
        let backend = try backend([
            GuideFixtures.text("guide-invalid.json"),
            GuideFixtures.text("guide-sample-pr.json"),
        ])
        let generator = GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend)

        let result = await generator.generate(input)

        guard case .ready = result else {
            Issue.record("Expected a Guide, got \(result)")
            return
        }
        let prompts = await backend.prompts
        #expect(prompts.count == 2)
        #expect(await backend.sessionCount == 1)
        let correction = try #require(prompts.last)
        #expect(correction.context.isEmpty)
        #expect(correction.outputSchema == GuideSchema.outputSchema)
        #expect(correction.instructions.contains("names hunk 7 of Sources/Sync/ConflictResolver.swift"))
        #expect(correction.instructions.contains("Tests/Fixtures/conflicts.json is in a core section"))
    }

    @Test func repliesThatStayInvalidFailClosed() async throws {
        let input = try GuideFixtures.sampleInput()
        let backend = try backend([GuideFixtures.text("guide-invalid.json")])
        let generator = GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend)

        let result = await generator.generate(input)

        guard case let .failed(.invalidGuide(error)) = result else {
            Issue.record("Expected a rejected Guide, got \(result)")
            return
        }
        #expect(error.problems.contains(.unknownSectionInReadingOrder("appendix")))
        #expect(await backend.prompts.count == generator.maxAttempts)
    }

    @Test func aReplyThatIsNotJSONIsRetriedThenRejected() async throws {
        let input = try GuideFixtures.sampleInput()
        let backend = backend(["Sure! Here is the guide you asked for."])
        let generator = GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend)

        let result = await generator.generate(input)

        #expect(result == .failed(.invalidGuide(GuideValidationError(problems: [.notAnObject]))))
        let prompts = await backend.prompts
        #expect(prompts.count == 2)
        #expect(prompts.last?.instructions.contains("The reply must be one JSON object.") == true)
    }

    @Test func agentErrorsAreReportedAsIs() async throws {
        let input = try GuideFixtures.sampleInput()
        let backend = FakeBackend { _ in throw AgentError.timedOut(seconds: 300) }
        let generator = GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend)

        let result = await generator.generate(input)

        #expect(result == .failed(.agent(.timedOut(seconds: 300))))
        if case let .failed(failure) = result {
            #expect(failure.message == "The agent didn't answer within 300 seconds.")
        }
        let unavailable = GuideGenerator(
            settings: GuideFixtures.activeSettings,
            backend: UnavailableBackend(kind: .codexACP, reason: "Codex via ACP runs only in LinUI for Mac.")
        )
        #expect(await unavailable.generate(input)
            == .failed(.agent(.unavailable("Codex via ACP runs only in LinUI for Mac."))))
    }

    @Test func aDiffWithoutFilesIsNotSent() async throws {
        var input = try GuideFixtures.sampleInput()
        input.diff.files = []
        let backend = backend(["{}"])
        let result = await GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend)
            .generate(input)

        #expect(result == .failed(.noFiles))
        #expect(await backend.sessionCount == 0)
    }

    // MARK: Opt-in

    @Test(arguments: [
        (AgentSettings(), GuideAgentOffReason.disabled),
        (AgentSettings(isEnabled: false, acknowledgedPrivacyNote: AgentPrivacyNote.version), .disabled),
        (AgentSettings(isEnabled: true), .privacyNoteNotAcknowledged),
        (
            AgentSettings(isEnabled: true, acknowledgedPrivacyNote: AgentPrivacyNote.version - 1),
            .privacyNoteNotAcknowledged
        ),
        (
            AgentSettings(
                backend: .claudeCodeACP,
                isEnabled: true,
                acknowledgedPrivacyNote: AgentPrivacyNote.version
            ),
            .backendUnavailable(.claudeCodeACP)
        ),
    ])
    func nothingIsSentWhileTheAgentIsOff(settings: AgentSettings, reason: GuideAgentOffReason) async throws {
        let input = try GuideFixtures.sampleInput()
        let backend = try backend([GuideFixtures.text("guide-sample-pr.json")])
        let generator = GuideGenerator(settings: settings, backend: backend)

        #expect(!generator.isAgentOn)
        #expect(await generator.generate(input) == .agentOff(reason))
        #expect(await backend.sessionCount == 0)
        #expect(await backend.prompts.isEmpty)
        #expect(!reason.message.isEmpty)
    }

    @Test func activeSettingsWithoutABackendAreOffToo() async throws {
        let input = try GuideFixtures.sampleInput()
        let generator = GuideGenerator(settings: GuideFixtures.activeSettings, backend: nil)

        #expect(!generator.isAgentOn)
        #expect(await generator.generate(input) == .agentOff(.noBackend))
        #expect(GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend([])).isAgentOn)
    }

    // MARK: Over ACP

    /// The same path the app takes: ACPBackend talking to a scripted Codex
    /// that streams the Guide for the recorded pull request in chunks.
    @Test func aScriptedACPAgentProducesAValidGuide() async throws {
        let input = try GuideFixtures.pullRequest7Input()
        let reply = try GuideFixtures.text("guide-pr7.json")
        let third = reply.count / 3
        let pieces = [
            String(reply.prefix(third)),
            String(reply.dropFirst(third).prefix(third)),
            String(reply.dropFirst(2 * third)),
        ]
        let agent = ScriptedAgent { message, _ in
            let id = message["id"]
            switch message["method"]?.stringValue {
            case "initialize":
                return [ScriptedAgent.result(id, ScriptedAgent.initializeResult)]
            case "session/new":
                return [ScriptedAgent.result(id, ["sessionId": "session-1"])]
            case "session/prompt":
                return pieces.map { ScriptedAgent.chunk($0) } + [ScriptedAgent.result(
                    id,
                    ["stopReason": "end_turn"]
                )]
            default:
                return []
            }
        }
        let backend = ACPBackend(kind: .codexACP, workingDirectory: "/tmp/linui-agent") { agent }
        let generator = GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend)
        let log = ProgressLog()

        let result = await generator.generate(input) { log.record($0) }
        await backend.shutdown()

        guard case let .ready(guide) = result else {
            Issue.record("Expected a Guide, got \(result)")
            return
        }
        #expect(Set(guide.paths) == Set(input.files.map(\.file.filename)))
        #expect(guide.section(containing: "relay/bun.lock")?.kind == .generated)
        let sent = try #require(agent.received(method: "session/prompt").first?["params"]?["prompt"]?
            .arrayValue)
        let text = try #require(sent.first?["text"]?.stringValue)
        #expect(text == GuidePrompt.prompt(for: input).text)
        #expect(text.contains(#""readingOrder""#))
        // The chunks stream progress while the agent writes (PAS-3077).
        #expect(log.all.contains { progress in
            if case .writing(_, _, .some) = progress {
                return true
            }
            return false
        })
    }
}
