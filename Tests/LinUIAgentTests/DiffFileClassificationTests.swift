import Foundation
import GitHubAPI
@testable import LinUIAgent
import Testing

struct DiffFileClassificationTests {
    @Test(arguments: [
        ("Package.resolved", DiffFileClass.lowSignal),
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
        ("Tests/LinUIAgentTests/ReviewTests.swift", .test),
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
    func classifiesPaths(path: String, expected: DiffFileClass) {
        #expect(DiffFileClassifier.classify(path) == expected)
    }
}
