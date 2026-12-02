import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// Suggestions have a separate, versioned cache.
struct ReviewSuggestionCacheTests {
    private let pullRequest = PullRequestKey(owner: "Northwind", repo: "atlas-sync", number: 1287)
    private let suggestion = ReviewSuggestion(
        confidence: .medium,
        rationale: "maxRetries changes silently.",
        body: "Please call out the maxRetries change.",
        comments: [SuggestedReviewComment(
            id: 0,
            path: "Sources/Sync/ConflictResolver.swift",
            anchor: PatchAnchor(side: .right, line: 97),
            body: "Why 5?",
            severity: .blocking
        )]
    )

    @Test func theKeyIncludesTheSuggestionSchemaVersion() {
        let key = ReviewSuggestionCacheKey(pullRequest: pullRequest, headSHA: "4ACE5FE")
        #expect(key.pullRequest == pullRequest)
        #expect(key.schemaVersion == ReviewSuggestionSchema.version)
        #expect(key.fileName == "northwind~atlas-sync~1287~4ace5fe~v2.json")
    }

    @Test func theSameHeadHitsAndANewHeadMisses() async {
        let store = InMemoryReviewSuggestionStore()
        let key = ReviewSuggestionCacheKey(pullRequest: pullRequest, headSHA: "4ace5fe")
        await store.saveSuggestion(suggestion, for: key)

        #expect(await store.suggestion(for: key)?.suggestion == suggestion)
        #expect(await store.suggestion(for: ReviewSuggestionCacheKey(
            pullRequest: pullRequest,
            headSHA: "b0b0b0b"
        )) == nil)
        let otherVersion = ReviewSuggestionCacheKey(
            pullRequest: pullRequest,
            headSHA: "4ace5fe",
            schemaVersion: 99
        )
        #expect(await store.suggestion(for: otherVersion) == nil)
    }

    @Test func aVersionOneCacheEntryDoesNotSatisfyTheCurrentKey() async {
        let store = InMemoryReviewSuggestionStore()
        let oldKey = ReviewSuggestionCacheKey(pullRequest: pullRequest, headSHA: "4ace5fe", schemaVersion: 1)
        var old = suggestion
        old.schemaVersion = 1
        await store.saveSuggestion(old, for: oldKey)

        #expect(await store.suggestion(for: oldKey)?.suggestion == old)
        #expect(await store.suggestion(for: ReviewSuggestionCacheKey(
            pullRequest: pullRequest,
            headSHA: "4ace5fe"
        )) == nil)
    }

    @Test func aFileStoreKeepsSuggestionsAcrossLaunches() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("suggestions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = ReviewSuggestionCacheKey(pullRequest: pullRequest, headSHA: "4ace5fe")

        await FileReviewSuggestionStore(directory: directory).saveSuggestion(suggestion, for: key)
        let relaunched = FileReviewSuggestionStore(directory: directory)

        #expect(await relaunched.suggestion(for: key)?.suggestion == suggestion)
        #expect(await relaunched
            .suggestion(for: ReviewSuggestionCacheKey(pullRequest: pullRequest, headSHA: "b0b0b0b")) == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names == [key.fileName])
    }
}
