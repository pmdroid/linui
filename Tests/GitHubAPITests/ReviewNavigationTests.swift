import Foundation
import GitHubAPI
import Testing

@MainActor
struct ReviewNavigationTests {
    @Test func navigationWrapsAndHandlesEmptyOrChangedLists() {
        #expect(ReviewNavigation.step(from: nil, count: 0, forward: true) == nil)
        #expect(ReviewNavigation.step(from: nil, count: 3, forward: false) == 2)
        #expect(ReviewNavigation.step(from: 2, count: 3, forward: true) == 0)
        #expect(ReviewNavigation.step(from: 0, count: 3, forward: false) == 2)
        #expect(ReviewNavigation.step(from: 8, count: 3, forward: true) == 0)
    }

    @Test func viewedMarksExpire() throws {
        let suite = "review-navigation-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ViewedFilesStore(defaults: defaults)
        let ref = SamplePullRequest.ref
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.save(["a.swift@hash"], in: ref, head: "head", now: now)
        #expect(store.viewed(in: ref, now: now) == ["a.swift@hash"])
        let expired = now.addingTimeInterval(61 * 24 * 60 * 60)
        store.prune(now: expired)
        #expect(store.viewed(in: ref, now: now).isEmpty)
    }

    @Test func unchangedPatchesKeepTheirKeyEvenWhenBlobChanges() throws {
        var file = try #require(SamplePullRequest.snapshot().files.first { $0.patch != nil })
        let original = PullRequestFileDiff(file: file, threads: [])
        file.sha = "new"
        #expect(PullRequestFileDiff(file: file, threads: []).viewedKey == original.viewedKey)
        file.patch = (file.patch ?? "") + "\n+More"
        #expect(PullRequestFileDiff(file: file, threads: []).viewedKey != original.viewedKey)
    }
}
