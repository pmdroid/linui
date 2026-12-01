import Foundation
import GitHubAPI
import LinUICore
import Testing

/// The Review tab shows one linked pull request's diff inline at a time.
struct LinkedReviewChoicesTests {
    @Test func opensTheFirstPullRequestStillUnderReview() {
        let choices = LinkedReviewChoices([
            linked("merged", number: 1, status: "merged"),
            linked("draft", number: 2, status: "open", draft: true),
            linked("open", number: 3, status: "open"),
        ])
        #expect(choices.hasSeveral)
        #expect(choices.choices.map(\.id) == ["merged", "draft", "open"])
        #expect(choices.selected(nil)?.id == "draft")
    }

    @Test func aPickWinsWhileItIsStillLinked() {
        let choices = LinkedReviewChoices([
            linked("open", number: 3, status: "open"),
            linked("merged", number: 1, status: "merged"),
        ])
        #expect(choices.selected("merged")?.id == "merged")
        // An unlinked pick falls back to the default.
        #expect(choices.selected("gone")?.id == "open")
    }

    @Test func prefersAPullRequestThatCanLoadADiff() {
        let choices = LinkedReviewChoices([
            linked("no-repo", number: 4, status: "open", url: "https://example.com/review/4"),
            linked("closed", number: 5, status: "closed"),
        ])
        #expect(choices.choices[0].ref == nil)
        #expect(choices.selected(nil)?.id == "closed")
        #expect(choices.selected(nil)?.ref?.number == 5)
    }

    @Test func fallsBackToTheFirstWhenNoneCanLoad() {
        let choices = LinkedReviewChoices([
            linked("no-repo", number: 4, status: "open", url: "https://example.com/review/4"),
        ])
        #expect(!choices.hasSeveral)
        #expect(choices.selected(nil)?.id == "no-repo")
        #expect(LinkedReviewChoices([]).selected(nil) == nil)
    }

    /// The sample workspace's ARC-482 Review tab loads SamplePullRequest
    /// inline: its linked pull request resolves to the sample's ref, and
    /// the review model the tab creates ends up with the sample diff.
    @MainActor @Test func sampleIssueLoadsTheSampleDiffInline() async throws {
        let detail = try #require(SampleWorkspace.detail(forIssueID: "issue-arc-482"))
        let choice = try #require(LinkedReviewChoices(detail.linkedPullRequests).selected(nil))
        let ref = try #require(choice.ref)
        #expect(ref == SamplePullRequest.ref)

        let model = PullRequestReviewModel(ref: ref, store: ViewedFilesStore(defaults: scratchDefaults())) {
            try await SamplePullRequest.load($0)
        }
        await model.load()
        let diff = try #require(model.diff)
        #expect(diff.metadata.number == 1287)
        #expect(diff.files.count > 50)
        #expect(diff.files.contains { $0.threadCount > 0 })
    }

    private func linked(
        _ id: String,
        number: Int,
        status: String,
        draft: Bool = false,
        url: String? = nil
    ) -> LinkedPullRequest {
        let attachment = IssueAttachment(
            id: id,
            title: "PR \(number)",
            subtitle: nil,
            url: URL(string: url ?? "https://github.com/northwind/atlas-sync/pull/\(number)")!,
            sourceType: "github",
            metadata: IssueAttachment.Metadata(
                number: number,
                status: status,
                draft: draft,
                repository: url == nil ? "northwind/atlas-sync" : nil
            )
        )
        return LinkedPullRequest(attachment: attachment)!
    }

    private func scratchDefaults() -> UserDefaults {
        let name = "LinkedReviewChoicesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
