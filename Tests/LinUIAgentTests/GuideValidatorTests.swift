import Foundation
import GitHubAPI
@testable import LinUIAgent
import Testing

struct GuideValidatorTests {
    // MARK: Valid Guides

    @Test func theSampleGuideCoversEveryFileExactlyOnce() throws {
        let input = try GuideFixtures.sampleInput()
        let guide = try GuideValidator.validate(
            GuideFixtures.json("guide-sample-pr.json"),
            files: input.files
        )

        #expect(input.files.count == 60)
        #expect(guide.paths.count == input.files.count)
        #expect(Set(guide.paths) == Set(input.files.map(\.file.filename)))
        #expect(guide.schemaVersion == GuideSchema.version)
        #expect(guide.overview.hasPrefix("Replaces last-writer-wins"))
        #expect(guide.section(containing: "Sources/Features/Feature17/Feature17Store.swift")?
            .id == "call-sites")
    }

    @Test func sectionsComeInKindOrderAndReadingOrderStaysTheAgents() throws {
        let input = try GuideFixtures.sampleInput()
        let guide = try GuideValidator.validate(
            GuideFixtures.json("guide-sample-pr.json"),
            files: input.files
        )

        #expect(guide.sections.map(\.kind) == [.core, .supporting, .supporting, .tests, .generated])
        // Within a kind the agent's order stays.
        #expect(guide.sections.map(\.id) == [
            "vector-clocks", "call-sites", "legacy-clocks", "clock-tests", "fixtures",
        ])
        #expect(guide.readingOrder == [
            "vector-clocks", "legacy-clocks", "call-sites", "clock-tests", "fixtures",
        ])
        #expect(guide.sectionsInReadingOrder.map(\.id) == guide.readingOrder)
    }

    @Test func hunkRefsCarryTheDiffsHeadersAndLineRanges() throws {
        let input = try GuideFixtures.sampleInput()
        let guide = try GuideValidator.validate(
            GuideFixtures.json("guide-sample-pr.json"),
            files: input.files
        )
        let core = try #require(guide.section(id: "vector-clocks"))
        let resolver = try #require(core.files.first { $0.path == "Sources/Sync/ConflictResolver.swift" })

        #expect(resolver.hunks.map(\.id) == [0, 1])
        #expect(resolver.hunks[0].header == "@@ -38,12 +38,18 @@ struct ConflictResolver {")
        #expect(resolver.hunks[0].oldLines == GuideLineRange(start: 38, count: 12))
        #expect(resolver.hunks[1].newLines == GuideLineRange(start: 96, count: 3))
        // No hunks listed means all of them; files without a text diff have none.
        #expect(core.files.first { $0.path == "Sources/Sync/VectorClock.swift" }?.hunks.map(\.id) == [0])
        let fixtures = try #require(guide.section(id: "fixtures"))
        #expect(fixtures.files == [GuideFileRef(path: "Tests/Fixtures/conflicts.json")])

        let risk = try #require(guide.risks.first)
        #expect(risk.refs.first?.hunk?.header == "@@ -90,3 +96,3 @@ extension ConflictResolver {")
    }

    @Test func linUIFixesCollapseForCoreTestsAndGenerated() throws {
        let input = try GuideFixtures.sampleInput()
        var value = try GuideFixtures.json("guide-sample-pr.json")
        value = try edit(value) { sections in
            sections[0]["collapsedByDefault"] = true // core
            sections[3]["collapsedByDefault"] = false // generated
            sections[1]["collapsedByDefault"] = false // supporting: the agent's call
        }
        let guide = try GuideValidator.validate(value, files: input.files)

        #expect(guide.section(id: "vector-clocks")?.collapsedByDefault == false)
        #expect(guide.section(id: "fixtures")?.collapsedByDefault == true)
        #expect(guide.section(id: "call-sites")?.collapsedByDefault == false)
        #expect(guide.section(id: "legacy-clocks")?.collapsedByDefault == false)
    }

    @Test func sectionsMissingFromTheReadingOrderAreAddedInKindOrder() throws {
        let input = try GuideFixtures.sampleInput()
        var value = try GuideFixtures.json("guide-sample-pr.json")
        value = try edit(value, readingOrder: ["call-sites"])
        let guide = try GuideValidator.validate(value, files: input.files)

        #expect(guide.readingOrder == [
            "call-sites", "vector-clocks", "legacy-clocks", "clock-tests", "fixtures",
        ])
    }

    @Test func aGuideRoundTripsThroughCodable() throws {
        let input = try GuideFixtures.sampleInput()
        let guide = try GuideValidator.validate(
            GuideFixtures.json("guide-sample-pr.json"),
            files: input.files
        )
        let data = try JSONEncoder().encode(guide)

        #expect(try JSONDecoder().decode(Guide.self, from: data) == guide)
    }

    // MARK: Rejected payloads

    @Test func theInvalidFixtureFailsClosedWithEveryProblem() throws {
        let input = try GuideFixtures.sampleInput()
        let error = try #require(throws: GuideValidationError.self) {
            try GuideValidator.validate(GuideFixtures.json("guide-invalid.json"), files: input.files)
        }
        let problems = error.problems

        #expect(problems.contains(.unknownHunk(
            field: "sections[0].files[0].hunks[1]",
            path: "Sources/Sync/ConflictResolver.swift",
            hunk: 7
        )))
        #expect(problems.contains(.unknownFile(
            field: "sections[0].files[2].path",
            path: "Sources/Sync/Clock.swift"
        )))
        #expect(problems.contains(.unknownKind(field: "sections[1].kind", value: "documentation")))
        #expect(problems.contains(.fileInSeveralSections(
            path: "Sources/Sync/ConflictResolver.swift",
            sections: ["core", "more-core"]
        )))
        #expect(problems.contains(.misplacedFile(
            path: "Tests/Fixtures/conflicts.json",
            required: .generated,
            actual: .core
        )))
        #expect(problems.contains(.missingFile("Sources/Features/Feature01/Feature01Store.swift")))
        #expect(problems.contains(.unknownHunk(
            field: "risks[0].refs[0].hunk",
            path: "Sources/Sync/ConflictResolver.swift",
            hunk: 4
        )))
        #expect(problems.contains(.unknownSectionInReadingOrder("appendix")))
        #expect(error.errorDescription?.hasPrefix("The agent's guide didn't match this pull request") == true)
    }

    private static let malformed: [(JSONValue, GuideProblem)] = [
        (.array([]), .notAnObject),
        (["sections": [], "risks": [], "readingOrder": []], .missingField("overview")),
        (["overview": "  ", "sections": [], "risks": [], "readingOrder": []], .missingField("overview")),
        (
            ["overview": "x", "sections": "core", "risks": [], "readingOrder": []],
            .wrongType(field: "sections", expected: "an array")
        ),
        (["overview": "x", "sections": [], "risks": [], "readingOrder": []], .missingField("sections")),
        (["overview": "x", "sections": [], "readingOrder": []], .missingField("risks")),
    ]

    @Test(arguments: malformed)
    func malformedRepliesAreRejected(value: JSONValue, problem: GuideProblem) throws {
        let input = try GuideFixtures.sampleInput()
        let error = try #require(throws: GuideValidationError.self) {
            try GuideValidator.validate(value, files: input.files)
        }
        #expect(error.problems.contains(problem))
    }

    @Test func aSectionWithoutRequiredFieldsIsRejected() throws {
        let input = try GuideFixtures.sampleInput()
        let value = try edit(GuideFixtures.json("guide-sample-pr.json")) { sections in
            sections[0]["title"] = nil
            sections[0]["collapsedByDefault"] = "no"
            sections[1]["files"] = []
            sections[3]["id"] = "call-sites"
        }
        let error = try #require(throws: GuideValidationError.self) {
            try GuideValidator.validate(value, files: input.files)
        }

        #expect(error.problems.contains(.missingField("sections[0].title")))
        #expect(error.problems.contains(.wrongType(
            field: "sections[0].collapsedByDefault",
            expected: "true or false"
        )))
        #expect(error.problems.contains(.missingField("sections[1].files")))
        #expect(error.problems.contains(.duplicateSectionID("call-sites")))
    }

    @Test func aGuideForAnotherDiffIsRejected() throws {
        let other = try GuideFixtures.pullRequest7Input()
        let error = try #require(throws: GuideValidationError.self) {
            try GuideValidator.validate(GuideFixtures.json("guide-sample-pr.json"), files: other.files)
        }
        #expect(error.problems.contains(.missingFile("relay/bun.lock")))
        #expect(error.problems.contains(.unknownFile(
            field: "sections[0].files[0].path",
            path: "Sources/Sync/VectorClock.swift"
        )))
    }

    // MARK: Helpers

    /// Changes the fixture's sections (as mutable objects) and reading order.
    private func edit(
        _ value: JSONValue,
        readingOrder: [String]? = nil,
        sections change: (inout [[String: JSONValue]]) -> Void = { _ in }
    ) throws -> JSONValue {
        var root = try #require(value.objectValue)
        var sections = try #require(root["sections"]?.arrayValue).map { try #require($0.objectValue) }
        change(&sections)
        root["sections"] = .array(sections.map(JSONValue.object))
        if let readingOrder {
            root["readingOrder"] = .array(readingOrder.map(JSONValue.string))
        }
        return .object(root)
    }
}
