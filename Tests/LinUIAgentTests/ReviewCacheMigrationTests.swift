import Foundation
import LinUIAgent
import Testing

@MainActor
struct ReviewCacheMigrationTests {
    @Test func launchRemovesObsoletePreferencesAndCache() throws {
        let suite = "review-migration-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let obsolete = cache.appendingPathComponent("Guides")
        let current = cache.appendingPathComponent("ReviewSuggestions")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: cache)
        }
        try FileManager.default.createDirectory(at: obsolete, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        defaults.set("guide", forKey: "review.tab")
        defaults.set("grouped", forKey: "review.diffGrouping")
        defaults.set("split", forKey: "review.diffLayout")

        ReviewCacheMigration.run(defaults: defaults, cacheDirectory: cache)

        #expect(defaults.object(forKey: "review.tab") == nil)
        #expect(defaults.object(forKey: "review.diffGrouping") == nil)
        #expect(defaults.string(forKey: "review.diffLayout") == "split")
        #expect(!FileManager.default.fileExists(atPath: obsolete.path))
        #expect(FileManager.default.fileExists(atPath: current.path))
    }

    @Test func removedRunKindStillDecodes() throws {
        let kind = try JSONDecoder().decode(AgentJob.Kind.self, from: Data("\"guide\"".utf8))
        #expect(kind == .legacy)
    }
}
