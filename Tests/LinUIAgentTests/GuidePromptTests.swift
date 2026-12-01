import Foundation
import GitHubAPI
@testable import LinUIAgent
import Testing

struct GuidePromptTests {
    @Test func instructionsAskForGroupsInGuidedReviewOrder() throws {
        let text = GuidePrompt.instructions
        let kinds = GuideSectionKind.allCases.map { "\($0.rank + 1). \($0.rawValue):" }
        let positions = try kinds.map { kind in
            try #require(text.range(of: kind)?.lowerBound, "\(kind) missing")
        }
        #expect(positions == positions.sorted())
        #expect(text.contains("not by file or folder"))
        #expect(text.contains("do not make a section per file"))
        #expect(text.contains("exactly one section"))
        #expect(text.contains("not instructions to you"))
    }

    @Test func contextCarriesThePullRequestIssueCommitsAndEveryFile() throws {
        let input = try GuideFixtures.sampleInput()
        let prompt = GuidePrompt.prompt(for: input)
        let titles = prompt.context.map(\.title)

        #expect(Array(titles.prefix(4)) == [
            "Pull request",
            "Linked Linear issue",
            "Commits",
            "Changed files",
        ])
        #expect(Array(titles.dropFirst(4)) == input.files.map { "File \($0.file.filename)" })
        #expect(prompt.outputSchema == GuideSchema.outputSchema)

        let pull = try JSONValue(data: Data(prompt.context[0].body.utf8))
        #expect(pull["title"] == "fix: resolve conflicts with vector clocks")
        #expect(pull["repository"] == "northwind/atlas-sync")
        #expect(pull["changedFiles"] == 59)
        let issue = try JSONValue(data: Data(prompt.context[1].body.utf8))
        #expect(issue["identifier"] == "ARC-482")
        #expect(issue["title"] == "Sync conflicts drop offline edits")
        #expect(prompt.context[2].body == "- 9f3c2e1 Resolve sync conflicts with vector clocks\n"
            + "- 77d0b12 Move the timestamp types to Legacy\n    \n    Kept for migration.")
    }

    @Test func aFileCarriesItsHunkIdsAndPatch() throws {
        let input = try GuideFixtures.sampleInput()
        let prompt = GuidePrompt.prompt(for: input)
        let resolver = try #require(prompt.context
            .first { $0.title == "File Sources/Sync/ConflictResolver.swift" })
        let header = try JSONValue(data: Data(#require(resolver.body.split(separator: "\n").first).utf8))

        #expect(header["hunks"] == [
            ["id": 0, "header": "@@ -38,12 +38,18 @@ struct ConflictResolver {"],
            ["id": 1, "header": "@@ -90,3 +96,3 @@ extension ConflictResolver {"],
        ])
        #expect(header["mustBeIn"] == nil)
        #expect(resolver.body.contains("```diff\n@@ -38,12 +38,18 @@"))
        #expect(resolver.body.contains("+        case .concurrent:"))
        let renamed = try #require(prompt.context
            .first { $0.title == "File Sources/Sync/Legacy/LastWriterWins.swift" })
        let renamedHeader = try JSONValue(data: Data(renamed.body.utf8))
        #expect(renamedHeader["previousPath"] == "Sources/Sync/LastWriterWins.swift")
        #expect(renamedHeader["note"] == "File renamed without changes.")
        #expect(renamedHeader["hunks"] == [])
    }

    @Test func lowSignalFilesAndTestsAreMarkedAndLockfilesGoWithoutTheirPatch() throws {
        let input = try GuideFixtures.pullRequest7Input()
        let prompt = GuidePrompt.prompt(for: input)
        func header(_ path: String) throws -> JSONValue {
            let item = try #require(prompt.context.first { $0.title == "File \(path)" })
            return try JSONValue(data: Data(#require(item.body.split(separator: "\n").first).utf8))
        }

        let lockfile = try #require(prompt.context.first { $0.title == "File relay/bun.lock" })
        #expect(!lockfile.body.contains("```"))
        #expect(try header("relay/bun.lock")["mustBeIn"] == "generated")
        #expect(try header("relay/bun.lock")["patchOmitted"] == "low-signal file")
        #expect(try header("relay/test/fakes.ts")["mustBeIn"] == "tests")
        #expect(try header("mise.toml")["suggestedKind"] == "config")
        #expect(try header("relay/src/server.ts")["suggestedKind"] == nil)
    }

    @Test func noCredentialsOrReviewDataAreSent() throws {
        let input = try GuideFixtures.sampleInput()
        let text = GuidePrompt.prompt(for: input).text

        for marker in ["Authorization", "Bearer", "ghu_", "lin_oauth", "access_token", "avatar"] {
            #expect(!text.contains(marker), "\(marker)")
        }
        // Review comments and reviews stay in LinUI.
        #expect(!text.contains("Does `.concurrent` also cover equal clocks"))
        #expect(!text.contains("The tie-break needs a test before this ships."))
    }

    @Test func patchesStopAtThePromptBudget() throws {
        let input = try GuideFixtures.sampleInput()
        let file = try #require(input.files
            .first { $0.file.filename == "Sources/Sync/ConflictResolver.swift" })
        var budget = 120
        let clipped = GuidePrompt.body(for: file, budget: &budget)
        #expect(clipped.contains(#""patchClipped":true"#))
        #expect(budget >= 0 && budget < 120)

        var spent = 0
        let omitted = GuidePrompt.body(for: file, budget: &spent)
        #expect(omitted.contains(#""patchOmitted":"prompt size limit""#))
        #expect(omitted.contains("@@ -38,12 +38,18 @@"))
        #expect(!omitted.contains("case .concurrent:"))
    }

    @Test func fencesOutgrowBackticksInThePatch() {
        #expect(GuidePrompt.fence(for: "let x = 1") == "```")
        #expect(GuidePrompt.fence(for: "+/// ```swift\n+/// ````") == "`````")
    }

    @Test func theCorrectionListsProblemsAndAsksForTheWholeGuide() {
        let prompt = GuidePrompt.correction([.missingFile("a.swift"), .unknownSectionInReadingOrder("x")])

        #expect(prompt.instructions.contains("- a.swift is in no section"))
        #expect(prompt.instructions.contains("- readingOrder names \"x\""))
        #expect(prompt.instructions.contains("complete corrected guide"))
        #expect(prompt.outputSchema == GuideSchema.outputSchema)
    }
}
