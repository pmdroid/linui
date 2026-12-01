import AppKit
import Foundation
import GitHubAPI
import LinUIAgent
@testable import LinUICore
@testable import LinUIFeatures
import SwiftUI
import Testing

/// The issue Review tab's Guide and Diff tabs, driven by the sample
/// workspace's fixture Guide (PAS-3076). The layout logic itself is in
/// LinUIAgent and tested on Linux (GuideOutlineTests); these check the
/// review session wires it up and draw the tabs in Light and Dark.
@MainActor
struct GuideTabTests {
    private func sampleSession() async throws -> (PullRequestReviewSession, PullRequestDiff) {
        let detail = try #require(SampleWorkspace.detail(forIssueID: "issue-arc-482"))
        let choice = try #require(LinkedReviewChoices(detail.linkedPullRequests).selected(nil))
        let request = try PullRequestWindowRequest(
            ref: #require(choice.ref),
            issueURL: detail.url,
            issueIdentifier: detail.identifier,
            usesSampleData: true
        )
        let session = PullRequestReviewSession(
            request: request,
            github: nil,
            linkedIssue: GuideLinkedIssue(detail)
        )
        await session.model.load()
        let diff = try #require(session.model.diff)
        return (session, diff)
    }

    private func settle(_ guide: ReviewGuideModel) async {
        for _ in 0 ..< 300 where guide.isGenerating {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func theSampleReviewTabShowsTheFixtureGuideOffline() async throws {
        let (session, diff) = try await sampleSession()

        // The agent is off, but the sample workspace never needs it.
        session.guide.update(diff: diff, settings: AgentSettings(), autoStart: true)
        await settle(session.guide)

        #expect(session.guide.phase == .ready)
        let outline = try #require(session.guide.outline)
        #expect(outline.sections.first?.kind == .core)
        var expansion = GuideExpansion(outline: outline)
        #expect(outline.visibleHunks(in: "clock-tests", expansion: expansion).isEmpty)
        expansion.toggle("clock-tests")
        #expect(!outline.visibleHunks(in: "clock-tests", expansion: expansion).isEmpty)
        // Grouped lists the Guide's sections, not one flat list of files.
        #expect(outline.diffGroups.map(\.title) == outline.sections.map(\.title))
        #expect(outline.diffGroups.count > 1)
    }

    @Test func aLiveReviewWithTheAgentOffAsksToOptInAndSendsNothing() {
        let diff = PullRequestDiff(SamplePullRequest.snapshot())
        let request = PullRequestWindowRequest(
            ref: SamplePullRequest.ref,
            issueURL: nil,
            issueIdentifier: "ARC-482",
            usesSampleData: false
        )
        let session = PullRequestReviewSession(request: request, github: nil)

        session.guide.update(diff: diff, settings: AgentSettings(), autoStart: true)

        #expect(session.guide.phase == .agentOff(.disabled))
        #expect(!session.guide.isGenerating)
        #expect(session.guide.outline == nil)
    }

    // MARK: Snapshots

    @Test(arguments: ThemeAppearance.allCases)
    func guideTabSnapshot(appearance: ThemeAppearance) async throws {
        let (session, diff) = try await sampleSession()
        session.guide.update(diff: diff, settings: AgentSettings(), autoStart: true)
        await settle(session.guide)
        let view = GuideTabView(
            guide: session.guide,
            diff: diff,
            layout: .split,
            agent: nil,
            showInDiff: { _ in },
            showDiff: {}
        )
        .environment(session.composer)
        .frame(width: 960, height: 860)
        .background(LinUITheme.detail)

        let image = try Snapshot.render(view, appearance: appearance, name: "guide-tab-\(appearance)")

        let palette = ThemePalette.palette(for: appearance)
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 2, y: 2)), palette.detail))
    }

    @Test(arguments: ThemeAppearance.allCases)
    func guideTabWithTheAgentOffSnapshot(appearance: ThemeAppearance) throws {
        let view = GuideAgentOffView(
            reason: .privacyNoteNotAcknowledged,
            agent: AgentPreferences(),
            showDiff: {}
        )
        .frame(width: 760, height: 520)
        .background(LinUITheme.detail)

        let image = try Snapshot.render(
            view,
            appearance: appearance,
            name: "guide-tab-agent-off-\(appearance)"
        )

        let palette = ThemePalette.palette(for: appearance)
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 2, y: 2)), palette.detail))
    }

    @Test(arguments: ThemeAppearance.allCases)
    func groupedFileListSnapshot(appearance: ThemeAppearance) async throws {
        let (session, diff) = try await sampleSession()
        session.guide.update(diff: diff, settings: AgentSettings(), autoStart: true)
        await settle(session.guide)
        let groups = try #require(session.guide.outline?.diffGroups)
        let view = PullRequestFileList(
            diff: diff,
            model: session.model,
            selection: .constant(nil),
            groups: groups
        )
        .frame(width: 340, height: 620)

        _ = try Snapshot.render(view, appearance: appearance, name: "diff-grouped-files-\(appearance)")
    }
}
