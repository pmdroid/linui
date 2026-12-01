import Foundation
@testable import LinUIAgent
import Testing

/// An in-process backend: what triage tests (and the sample workspace) use
/// instead of a real agent.
actor FakeBackend: AgentBackend {
    nonisolated let kind = AgentBackendKind.codexACP
    private let answer: @Sendable (AgentPrompt) throws -> String
    private(set) var prompts: [AgentPrompt] = []
    private(set) var isShutDown = false
    private(set) var sessionCount = 0

    init(answer: @escaping @Sendable (AgentPrompt) throws -> String) {
        self.answer = answer
    }

    func startSession() async throws -> any AgentSession {
        guard !isShutDown else {
            throw AgentError.shutDown
        }
        sessionCount += 1
        return FakeSession(id: "fake-\(sessionCount)", backend: self)
    }

    func shutdown() async {
        isShutDown = true
    }

    fileprivate func reply(to prompt: AgentPrompt) throws -> AgentReply {
        guard !isShutDown else {
            throw AgentError.shutDown
        }
        prompts.append(prompt)
        return try AgentReply.answering(prompt, text: answer(prompt))
    }
}

private struct FakeSession: AgentSession {
    let id: String
    let backend: FakeBackend

    func prompt(_ prompt: AgentPrompt) async throws -> AgentReply {
        try await backend.reply(to: prompt)
    }

    func cancel() async {}
}

struct FakeBackendTests {
    private let schema: JSONValue = [
        "type": "object",
        "properties": ["priority": ["type": "string"], "summary": ["type": "string"]],
        "required": ["priority", "summary"],
    ]

    private struct Triage: Decodable, Equatable {
        var priority: String
        var summary: String
    }

    @Test func completesAPromptWithStructuredJSON() async throws {
        let backend = FakeBackend { _ in #"{"priority": "soon", "summary": "Review the vector-clock fix"}"# }
        let session = try await backend.startSession()
        let prompt = AgentPrompt(
            instructions: "Triage this notification.",
            context: [AgentContextItem(title: "Notification", body: "Pascal asked you to review ATL-12")],
            outputSchema: schema
        )
        let reply = try await session.prompt(prompt)

        #expect(reply.stopReason == .endTurn)
        #expect(reply.structured == ["priority": "soon", "summary": "Review the vector-clock fix"])
        let decoded = try #require(reply.structured).decode(Triage.self)
        #expect(decoded == Triage(priority: "soon", summary: "Review the vector-clock fix"))
        #expect(await backend.prompts == [prompt])
    }

    @Test func aReplyThatIsNotJSONFailsReadably() async throws {
        let backend = FakeBackend { _ in "I think this one can wait." }
        let session = try await backend.startSession()
        await #expect(throws: AgentError.invalidOutput("I think this one can wait.")) {
            _ = try await session.prompt(AgentPrompt(instructions: "Triage", outputSchema: schema))
        }
        let message = AgentError.invalidOutput("I think this one can wait.").localizedDescription
        #expect(message.contains("wasn't the JSON LinUI asked for"))
    }

    @Test func plainPromptsReturnText() async throws {
        let backend = FakeBackend { prompt in "echo: \(prompt.instructions)" }
        let reply = try await backend.startSession().prompt(AgentPrompt(instructions: "hi"))
        #expect(reply.text == "echo: hi")
        #expect(reply.structured == nil)
    }

    @Test func shutDownBackendsRefuseNewWork() async throws {
        let backend = FakeBackend { _ in "{}" }
        let session = try await backend.startSession()
        await backend.shutdown()
        await #expect(throws: AgentError.shutDown) {
            _ = try await session.prompt(AgentPrompt(instructions: "x"))
        }
        await #expect(throws: AgentError.shutDown) {
            _ = try await backend.startSession()
        }
    }

    @Test func promptTextCarriesContextAndTheSchema() {
        let prompt = AgentPrompt(
            instructions: "  Triage.\n",
            context: [
                AgentContextItem(title: "Notification", body: "Body one"),
                AgentContextItem(title: "Issue ATL-12", body: "Body two"),
            ],
            outputSchema: ["type": "object"]
        )
        let text = prompt.text
        #expect(text.hasPrefix("Triage.\n\n## Notification\n\nBody one\n\n## Issue ATL-12\n\nBody two"))
        #expect(text.contains("Reply with one JSON value"))
        #expect(text.hasSuffix(#"{"type":"object"}"#))
        #expect(!AgentPrompt(instructions: "x").text.contains("Reply format"))
    }

    @Test(arguments: [
        (#"{"a":1}"#, ["a": 1] as JSONValue),
        ("```json\n{\"a\": 1}\n```", ["a": 1] as JSONValue),
        ("Here you go:\n```\n[1, 2]\n```\nDone.", [1, 2] as JSONValue),
        ("Sure! {\"a\": {\"b\": true}} Hope that helps.", ["a": ["b": true]] as JSONValue),
    ])
    func structuredOutputIsFoundInCommonWrappings(text: String, expected: JSONValue) {
        #expect(StructuredOutput.parse(text) == expected)
    }

    @Test(arguments: ["", "plain words", "42", "\"just a string\"", "{not json}"])
    func textWithoutAJSONObjectHasNoStructuredOutput(text: String) {
        #expect(StructuredOutput.parse(text) == nil)
    }

    @Test func jsonValuesRoundTrip() throws {
        let value: JSONValue = ["n": 1.5, "i": 3, "s": "x/y", "b": false, "z": nil, "a": [1, "two"]]
        let data = try value.encoded()
        #expect(String(bytes: data, encoding: .utf8) ==
            #"{"a":[1,"two"],"b":false,"i":3,"n":1.5,"s":"x/y","z":null}"#)
        #expect(try JSONValue(data: data) == value)
    }
}

struct LineSplitterTests {
    @Test func splitsNewlineDelimitedMessagesAcrossReads() {
        var splitter = LineSplitter()
        #expect(splitter.append(Data(#"{"a":1}"#.utf8)) == [])
        #expect(splitter.append(Data("\n{\"b\":2}\r\n\n{\"c\"".utf8)) == [
            Data(#"{"a":1}"#.utf8),
            Data(#"{"b":2}"#.utf8),
        ])
        #expect(splitter.append(Data(":3}\n".utf8)) == [Data(#"{"c":3}"#.utf8)])
        #expect(splitter.finish() == [])
    }

    @Test func finishReturnsAnUnterminatedLastLine() {
        var splitter = LineSplitter()
        #expect(splitter.append(Data("one\ntwo".utf8)) == [Data("one".utf8)])
        #expect(splitter.finish() == [Data("two".utf8)])
        #expect(splitter.finish() == [])
    }
}
