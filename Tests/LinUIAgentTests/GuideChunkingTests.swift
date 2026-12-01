import Foundation
import GitHubAPI
@testable import LinUIAgent
import Testing

/// Answers each Guide prompt with a valid Guide for exactly the files it
/// lists, the way an agent would: low-signal files in `generated`, tests in
/// `tests`, config in `config`, the part's first source file as its core
/// change and the rest as "Call sites". Every part uses the same section
/// ids, so the merge has to make them unique.
enum PartAnswers {
    static func paths(in prompt: AgentPrompt) -> [String] {
        prompt.context.compactMap { item in
            item.title.hasPrefix("File ") ? String(item.title.dropFirst("File ".count)) : nil
        }
    }

    static func partNumber(of prompt: AgentPrompt) -> Int {
        let note = prompt.context.first { $0.title == "Changed files" }?.body ?? ""
        guard let range = note.range(of: "This is part ") else {
            return 1
        }
        return Int(note[range.upperBound...].prefix { $0.isNumber }) ?? 1
    }

    private struct Group {
        var id: String
        var kind: GuideSectionKind
        var title: String
        var paths: [String]
    }

    static func guide(for prompt: AgentPrompt) -> String {
        let part = partNumber(of: prompt)
        var groups: [Group] = []
        func add(_ path: String, id: String, kind: GuideSectionKind, title: String) {
            if let index = groups.firstIndex(where: { $0.id == id }) {
                groups[index].paths.append(path)
            } else {
                groups.append(Group(id: id, kind: kind, title: title, paths: [path]))
            }
        }
        for path in paths(in: prompt) {
            switch GuideFileClassifier.classify(path) {
            case .lowSignal:
                add(path, id: "generated", kind: .generated, title: "Fixtures and generated files")
            case .test:
                add(path, id: "tests", kind: .tests, title: "Tests")
            case .config:
                add(path, id: "config", kind: .config, title: "Build settings")
            case .unclassified where !groups.contains { $0.kind == .core }:
                add(path, id: "core", kind: .core, title: "Core change of part \(part)")
            case .unclassified:
                add(path, id: "call-sites", kind: .supporting, title: "Call sites")
            }
        }
        let sections: [JSONValue] = groups.map { group in
            [
                "id": .string(group.id),
                "kind": .string(group.kind.rawValue),
                "title": .string(group.title),
                "explanation": "Changes for this part.",
                "collapsedByDefault": false,
                "files": .array(group.paths.map { ["path": .string($0)] }),
            ]
        }
        let first = groups.first?.paths.first ?? ""
        let reply: JSONValue = [
            "overview": .string("Part \(part) overview."),
            "sections": .array(sections),
            "risks": [["note": .string("Risk from part \(part)."), "refs": [["path": .string(first)]]]],
            "readingOrder": .array(groups.reversed().map { .string($0.id) }),
        ]
        return (try? reply.encoded()).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }
}

/// A backend whose sessions stream each reply in pieces through
/// `prompt(_:onText:)`, like ACP's `agent_message_chunk`s.
actor StreamingBackend: AgentBackend {
    nonisolated let kind = AgentBackendKind.codexACP
    private let answer: @Sendable (AgentPrompt) -> String
    private(set) var prompts: [AgentPrompt] = []

    init(answer: @escaping @Sendable (AgentPrompt) -> String) {
        self.answer = answer
    }

    func startSession() async throws -> any AgentSession {
        StreamingSession(backend: self)
    }

    func shutdown() async {}

    fileprivate func reply(to prompt: AgentPrompt) -> String {
        prompts.append(prompt)
        return answer(prompt)
    }
}

private struct StreamingSession: AgentSession {
    let id = "streaming"
    let backend: StreamingBackend

    func prompt(_ prompt: AgentPrompt) async throws -> AgentReply {
        try await self.prompt(prompt) { _ in }
    }

    func prompt(
        _ prompt: AgentPrompt,
        onText: @escaping @Sendable (String) -> Void
    ) async throws -> AgentReply {
        let text = await backend.reply(to: prompt)
        var rest = Substring(text)
        while !rest.isEmpty {
            onText(String(rest.prefix(7)))
            rest = rest.dropFirst(7)
        }
        return try AgentReply.answering(prompt, text: text)
    }

    func cancel() async {}
}

/// Large pull requests are split into parts, each prompted and validated on
/// its own, and merged into one Guide (PAS-3077).
struct GuideChunkingTests {
    /// The sample pull request (60 files) plus a lockfile, a snapshot and
    /// generated code.
    private func largeInput() throws -> GuideInput {
        var input = try GuideFixtures.sampleInput()
        var snapshot = SamplePullRequest.snapshot(now: Date(timeIntervalSince1970: 1_800_000_000))
        let patch = "@@ -1,2 +1,2 @@\n-old\n+new\n context"
        snapshot.files += [
            PullRequestFile(
                filename: "Package.resolved",
                status: "modified",
                additions: 1,
                deletions: 1,
                patch: patch
            ),
            PullRequestFile(
                filename: "Tests/SyncTests/__Snapshots__/BannerTests/banner.1.txt",
                status: "added",
                additions: 1,
                deletions: 0,
                patch: patch
            ),
            PullRequestFile(
                filename: "Sources/API/Generated/Schema.graphql.swift",
                status: "modified",
                additions: 1,
                deletions: 1,
                patch: patch
            ),
            PullRequestFile(
                filename: "Package.swift",
                status: "modified",
                additions: 1,
                deletions: 1,
                patch: patch
            ),
        ]
        input.diff = PullRequestDiff(snapshot)
        return input
    }

    private let fourParts = GuideChunking(maxFilesPerPart: 16, partBudget: 1_000_000)

    @Test func aPullRequestThatFitsIsOnePromptInDiffOrder() throws {
        let input = try GuideFixtures.sampleInput()
        let parts = GuideChunking.standard.parts(input.files)

        #expect(parts.count == 1)
        #expect(parts.first?.map(\.id) == input.files.map(\.id))
    }

    @Test func aLargePullRequestIsSplitIntoBoundedPartsCoveringEveryFile() {
        let body = (0 ..< 40).map { " line \($0)\n-old \($0)\n+new \($0)" }.joined(separator: "\n")
        let patch = "@@ -1,80 +1,80 @@\n" + body
        var snapshot = SamplePullRequest.snapshot()
        snapshot.files = (0 ..< 600).map { index in
            let name = switch index % 10 {
            case 3: "Tests/Feature\(index)Tests.swift"
            case 7: "Sources/Generated/Model\(index).generated.swift"
            default: "Sources/Feature\(index).swift"
            }
            return PullRequestFile(
                filename: name,
                status: "modified",
                additions: 40,
                deletions: 40,
                patch: patch
            )
        }
        let files = PullRequestDiff(snapshot).files

        let parts = GuideChunking.standard.parts(files)

        // 600 files and ~2,000 characters of patch each don't fit one prompt.
        #expect(parts.count > 1)
        for part in parts {
            #expect(part.count <= GuideChunking.standard.maxFilesPerPart)
            #expect(part.map(GuideChunking.cost).reduce(0, +) <= GuideChunking.standard.partBudget)
        }
        let all = parts.flatMap { $0.map(\.id) }
        #expect(all.count == files.count)
        #expect(Set(all) == Set(files.map(\.id)))
        // Source first, then tests, then generated files.
        let classes = parts.flatMap { $0.map { GuideFileClassifier.classify($0.file.filename) } }
        let order: [GuideFileClass] = [.unclassified, .test, .lowSignal]
        let ranks = classes.compactMap { order.firstIndex(of: $0) }
        #expect(ranks.count == classes.count)
        #expect(ranks == ranks.sorted())
        #expect(parts.first?
            .allSatisfy { GuideFileClassifier.classify($0.file.filename) == .unclassified } == true)
    }

    @Test func partsAreMergedIntoOneGroupedGuide() async throws {
        let input = try largeInput()
        let backend = StreamingBackend(answer: PartAnswers.guide)
        let log = ProgressLog()
        let generator = GuideGenerator(
            settings: GuideFixtures.activeSettings,
            backend: backend,
            chunking: fourParts
        )

        let result = await generator.generate(input) { log.record($0) }

        guard case let .ready(guide) = result else {
            Issue.record("Expected a Guide, got \(result)")
            return
        }
        let prompts = await backend.prompts
        #expect(prompts.count == 4)
        #expect(prompts.allSatisfy { PartAnswers.paths(in: $0).count <= 16 })
        #expect(prompts[2].context.contains { $0.body.contains("This is part 3 of 4") })

        // Every file in exactly one section, and nothing else.
        #expect(guide.paths.count == input.files.count)
        #expect(Set(guide.paths) == Set(input.files.map(\.file.filename)))
        #expect(GuideMerger.coverageProblems(of: guide, index: GuideDiffIndex(files: input.files)).isEmpty)
        // Classified files keep their kind.
        #expect(guide.section(containing: "Package.resolved")?.kind == .generated)
        #expect(guide.section(containing: "Tests/Fixtures/conflicts.json")?.kind == .generated)
        #expect(guide.section(containing: "Tests/SyncTests/__Snapshots__/BannerTests/banner.1.txt")?.kind
            == .generated)
        #expect(guide.section(containing: "Sources/API/Generated/Schema.graphql.swift")?.kind == .generated)
        #expect(guide.section(containing: "Tests/SyncTests/VectorClockTests.swift")?.kind == .tests)
        // Core first, then supporting, tests, config, generated.
        let ranks = guide.sections.map(\.kind.rank)
        #expect(ranks == ranks.sorted())
        #expect(guide.sections.first?.kind == .core)
        // Same kind and title merge; ids stay unique; reading order lists each once.
        #expect(guide.sections.count(where: { $0.title == "Call sites" }) == 1)
        #expect(guide.sections.count(where: { $0.kind == .generated }) == 1)
        let ids = guide.sections.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(guide.readingOrder == ids)
        #expect(guide.overview == "Part 1 overview.")
        #expect(guide.risks.count == 4)

        let progress = log.all
        #expect(progress.contains(.splitting(files: input.files.count, parts: 4)))
        #expect(progress.contains(.waitingForAgent(part: 3, of: 4, attempt: 1)))
        #expect(progress.contains(.writing(part: 2, of: 4, section: .core)))
        #expect(progress.last == .merging(parts: 4))
    }

    @Test func aPartThatStaysInvalidFailsTheWholeGuide() async throws {
        let input = try largeInput()
        let backend = StreamingBackend { prompt in
            // Part 3 leaves out its files.
            PartAnswers.partNumber(of: prompt) == 3 || prompt.context.isEmpty
                ? #"{"overview":"x","sections":[],"risks":[],"readingOrder":[]}"#
                : PartAnswers.guide(for: prompt)
        }
        let generator = GuideGenerator(
            settings: GuideFixtures.activeSettings,
            backend: backend,
            chunking: fourParts
        )

        let result = await generator.generate(input)

        guard case let .failed(.invalidGuide(error)) = result else {
            Issue.record("Expected a rejected Guide, got \(result)")
            return
        }
        #expect(error.problems.contains(.missingField("sections")))
        // Parts 1 and 2, then part 3 and its correction; part 4 never asked.
        #expect(await backend.prompts.count == 4)
    }

    @Test func theMergeCheckFindsFilesMissingOrTwice() {
        let files = PullRequestDiff(SamplePullRequest.snapshot()).files.prefix(3)
        let index = GuideDiffIndex(files: Array(files))
        let paths = files.map(\.file.filename)
        let guide = Guide(
            overview: "o",
            sections: [
                GuideSection(
                    id: "a", kind: .core, title: "A", explanation: "e", collapsedByDefault: false,
                    files: [GuideFileRef(path: paths[0]), GuideFileRef(path: paths[1])]
                ),
                GuideSection(
                    id: "b", kind: .supporting, title: "B", explanation: "e", collapsedByDefault: false,
                    files: [GuideFileRef(path: paths[1])]
                ),
            ],
            risks: [],
            readingOrder: ["a", "b"]
        )

        let problems = GuideMerger.coverageProblems(of: guide, index: index)

        #expect(problems.contains(.fileInSeveralSections(path: paths[1], sections: ["a", "b"])))
        #expect(problems.contains(.missingFile(paths[2])))
    }

    // MARK: Streaming progress

    @Test(arguments: [1, 3, 7, 64])
    func theWatcherFollowsTheSectionTheAgentIsWriting(chunkSize: Int) throws {
        let reply = try GuideFixtures.text("guide-sample-pr.json")
        var watcher = GuideReplyWatcher()
        var seen: [GuideSectionKind?] = []
        var rest = Substring(reply)
        while !rest.isEmpty {
            if watcher.receive(String(rest.prefix(chunkSize))) {
                seen.append(watcher.section)
            }
            rest = rest.dropFirst(chunkSize)
        }

        #expect(seen.first == .some(nil))
        #expect(seen.dropFirst().compactMap { $0 } == [.core, .supporting, .tests, .generated])
    }
}
