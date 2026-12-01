import Foundation
import GitHubAPI
@testable import LinUIAgent
import Testing

struct GuideClassificationTests {
    @Test(arguments: [
        ("Package.resolved", GuideFileClass.lowSignal),
        ("relay/bun.lock", .lowSignal),
        ("web/package-lock.json", .lowSignal),
        ("Cargo.lock", .lowSignal),
        ("go.sum", .lowSignal),
        ("ui/__snapshots__/Button.test.tsx.snap", .lowSignal),
        ("Tests/AppTests/__Snapshots__/InboxTests/testRow.1.png", .lowSignal),
        ("Sources/LinearGraphQL/Generated/Schema/Objects/Issue.graphql.swift", .lowSignal),
        ("Sources/Mocks/Mocks.generated.swift", .lowSignal),
        ("vendor/github.com/pkg/errors/errors.go", .lowSignal),
        ("api/v1/service.pb.go", .lowSignal),
        ("LinUI.xcodeproj/project.pbxproj", .lowSignal),
        ("Tests/LinUIAgentTests/Fixtures/issue-finear.json", .lowSignal),
        ("Tests/Fixtures/conflicts.json", .lowSignal),
        ("Tests/LinUIAgentTests/GuideValidatorTests.swift", .test),
        ("relay/test/fakes.ts", .test),
        ("web/src/button.test.tsx", .test),
        ("pkg/server/server_test.go", .test),
        ("app/test_models.py", .test),
        ("Sources/Sync/ConflictResolverTests.swift", .test),
        (".github/workflows/ci.yml", .config),
        ("Package.swift", .config),
        ("mise.toml", .config),
        ("relay/package.json", .config),
        ("relay/tsconfig.json", .config),
        (".swiftlint.yml", .config),
        ("App/Info.plist", .config),
        ("Sources/Sync/ConflictResolver.swift", .unclassified),
        ("README.md", .unclassified),
        ("Resources/conflict-banner@2x.png", .unclassified),
        ("Sources/Testing/Contest.swift", .unclassified),
    ])
    func classifiesPaths(path: String, expected: GuideFileClass) {
        #expect(GuideFileClassifier.classify(path) == expected)
    }

    @Test func onlyLowSignalFilesAndTestsHaveARequiredKind() {
        #expect(GuideFileClass.lowSignal.requiredKind == .generated)
        #expect(GuideFileClass.test.requiredKind == .tests)
        #expect(GuideFileClass.config.requiredKind == nil)
        #expect(GuideFileClass.config.suggestedKind == .config)
        #expect(GuideFileClass.unclassified.suggestedKind == nil)
    }

    /// The recorded pmdroid/linui#7: the Guide puts bun.lock in the
    /// low-signal section and both languages' tests in tests, both collapsed.
    @Test func theRecordedPullRequestGroupsLowSignalFilesAndTests() throws {
        let input = try GuideFixtures.pullRequest7Input()
        let guide = try GuideValidator.validate(GuideFixtures.json("guide-pr7.json"), files: input.files)

        #expect(input.files.count == 27)
        #expect(Set(guide.paths) == Set(input.files.map(\.file.filename)))
        let generated = try #require(guide.sections.first { $0.kind == .generated })
        #expect(generated.files.map(\.path) == ["relay/bun.lock"])
        #expect(generated.collapsedByDefault)
        let tests = try #require(guide.sections.first { $0.kind == .tests })
        #expect(Set(tests.files.map(\.path)) == [
            "relay/test/relay.test.ts", "relay/test/units.test.ts", "relay/test/http2.test.ts",
            "relay/test/fakes.ts", "Tests/PushRelayTests/PushRelayTests.swift",
        ])
        #expect(tests.collapsedByDefault)
        #expect(guide.sections.map(\.kind) == [.core, .supporting, .supporting, .tests, .config, .generated])
        #expect(guide.sections.first?.collapsedByDefault == false)

        // Every file LinUI classifies is where the classifier says.
        for file in input.files {
            let path = file.file.filename
            if let required = GuideFileClassifier.classify(path).requiredKind {
                #expect(guide.section(containing: path)?.kind == required, "\(path)")
            }
        }
    }

    @Test func aLockfileOutsideTheLowSignalSectionIsRejected() throws {
        let input = try GuideFixtures.pullRequest7Input()
        var root = try #require(GuideFixtures.json("guide-pr7.json").objectValue)
        var sections = try #require(root["sections"]?.arrayValue)
        // Move bun.lock into the core section and drop the generated one.
        var core = try #require(sections[0].objectValue)
        core["files"] = try .array(#require(core["files"]?.arrayValue) + [["path": "relay/bun.lock"]])
        sections[0] = .object(core)
        sections.removeLast()
        root["sections"] = .array(sections)
        root["readingOrder"] = ["relay-server"]

        let error = try #require(throws: GuideValidationError.self) {
            try GuideValidator.validate(.object(root), files: input.files)
        }
        #expect(error.problems == [.misplacedFile(
            path: "relay/bun.lock",
            required: .generated,
            actual: .core
        )])
    }

    @Test func aTestInTheCoreSectionIsRejected() throws {
        let input = try GuideFixtures.pullRequest7Input()
        var root = try #require(GuideFixtures.json("guide-pr7.json").objectValue)
        var sections = try #require(root["sections"]?.arrayValue)
        // Swap: relay/test/fakes.ts goes to core.
        var core = try #require(sections[0].objectValue)
        core["files"] = try .array(#require(core["files"]?.arrayValue) + [["path": "relay/test/fakes.ts"]])
        sections[0] = .object(core)
        var tests = try #require(sections[3].objectValue)
        tests["files"] = try .array(#require(tests["files"]?.arrayValue)
            .filter { $0["path"] != "relay/test/fakes.ts" })
        sections[3] = .object(tests)
        root["sections"] = .array(sections)

        let error = try #require(throws: GuideValidationError.self) {
            try GuideValidator.validate(.object(root), files: input.files)
        }
        #expect(error.problems == [.misplacedFile(
            path: "relay/test/fakes.ts",
            required: .tests,
            actual: .core
        )])
    }
}
