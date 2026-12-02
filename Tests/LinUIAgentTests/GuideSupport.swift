import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// Guide inputs and replies the Guide tests share.
enum GuideFixtures {
    /// Settings with the agent on and the current privacy note acknowledged.
    static let activeSettings = AgentSettings(
        backend: .codexACP,
        isEnabled: true,
        acknowledgedPrivacyNote: AgentPrivacyNote.version
    )

    /// The sample workspace's pull request (60 files) with ARC-482.
    static func sampleInput() throws -> GuideInput {
        let snapshot = SamplePullRequest.snapshot(now: Date(timeIntervalSince1970: 1_800_000_000))
        let issue = try #require(SampleWorkspace.detail(forIssueID: "issue-arc-482"))
        return GuideInput(
            diff: PullRequestDiff(snapshot),
            commits: [
                PullRequestCommit(sha: "9f3c2e1aa", message: "Resolve sync conflicts with vector clocks"),
                PullRequestCommit(
                    sha: "77d0b12bb",
                    message: "Move the timestamp types to Legacy\n\nKept for migration."
                ),
            ],
            issue: GuideLinkedIssue(issue)
        )
    }

    /// pmdroid/linui#7 as GitHub returned it (patches trimmed to the first
    /// lines of each hunk), with its real commits: a TypeScript server, a
    /// Swift client, tests in two languages, CI and package config, and
    /// bun.lock.
    static func pullRequest7Input() throws -> GuideInput {
        let ref = try #require(PullRequestURLParser.parse("https://github.com/pmdroid/linui/pull/7"))
        let snapshot = try PullRequestSnapshot(
            ref: ref,
            metadata: PullRequestDetailsDecoder.metadata(agentFixture("github-pr7-pull.json")),
            files: PullRequestFilesDecoder.decode(agentFixture("github-pr7-files.json")),
            comments: [],
            reviews: []
        )
        return try GuideInput(
            diff: PullRequestDiff(snapshot),
            commits: PullRequestCommitsDecoder.decode(githubFixture("pull-commits.json")),
            issue: GuideLinkedIssue(
                identifier: "PAS-3036",
                title: "Optional push relay for iOS notifications",
                description: "Linear has no per-user inbox webhook, so iOS push needs a relay."
            )
        )
    }

    static func json(_ name: String) throws -> JSONValue {
        try JSONValue(data: agentFixture(name))
    }

    static func text(_ name: String) throws -> String {
        try #require(String(bytes: agentFixture(name), encoding: .utf8))
    }
}

func agentFixture(_ name: String, file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

func githubFixture(_ name: String, file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("GitHubAPITests/Fixtures/\(name)")
    return try Data(contentsOf: url)
}

/// Collects progress reports from a generation.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [GuideProgress] = []

    var all: [GuideProgress] {
        lock.withLock { entries }
    }

    func record(_ progress: GuideProgress) {
        lock.withLock { entries.append(progress) }
    }
}
