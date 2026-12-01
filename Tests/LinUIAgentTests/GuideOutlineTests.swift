import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

/// The Guide tab's layout, driven by the sample workspace's fixture Guide:
/// sections in kind order with their hunks inline, which start collapsed,
/// what a click highlights, and the Diff tab's Grouped view (PAS-3076).
struct GuideOutlineTests {
    private func sampleDiff() -> PullRequestDiff {
        PullRequestDiff(SamplePullRequest.snapshot(now: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    private func sampleOutline() throws -> GuideOutline {
        let diff = sampleDiff()
        return try GuideOutline(guide: #require(SampleGuide.guide(for: diff)), diff: diff)
    }

    // MARK: Sample Guide

    @Test func theSampleGuideIsTheFixtureAndCoversEveryFile() throws {
        let diff = sampleDiff()
        #expect(try SampleGuide.json == GuideFixtures.json("guide-sample-pr.json"))
        let guide = try #require(SampleGuide.guide(for: diff))
        #expect(Set(guide.paths) == Set(diff.files.map(\.id)))
        #expect(guide.paths.count == diff.files.count)
    }

    @Test func theSampleGuideIsOnlyForTheSamplePullRequest() {
        var snapshot = SamplePullRequest.snapshot()
        snapshot.ref = PullRequestRef(key: PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 1))
        #expect(SampleGuide.guide(for: PullRequestDiff(snapshot)) == nil)
    }

    // MARK: Sections

    @Test func sectionsComeInKindOrderWithCoreFirst() throws {
        let outline = try sampleOutline()
        #expect(outline.sections.map(\.kind) == [.core, .supporting, .supporting, .tests, .generated])
        #expect(outline.sections.map(\.id) == [
            "vector-clocks", "call-sites", "legacy-clocks", "clock-tests", "fixtures",
        ])
        let core = try #require(outline.sections.first)
        #expect(core.title == "Vector clocks decide which edit wins")
        #expect(core.explanation.hasPrefix("ConflictResolver compares"))
        #expect(outline.overview.hasPrefix("Replaces last-writer-wins"))
        #expect(outline.unguidedFiles.isEmpty)
    }

    @Test func eachSectionCarriesItsFilesParsedHunks() throws {
        let outline = try sampleOutline()
        let core = try #require(outline.section(id: "vector-clocks"))
        #expect(core.files.map(\.path) == [
            "Sources/Sync/VectorClock.swift",
            "Sources/Sync/ConflictResolver.swift",
        ])
        let resolver = try #require(core.files.last)
        #expect(resolver.hunks.map(\.id) == [0, 1])
        #expect(resolver.hunks.first?.header == "@@ -38,12 +38,18 @@ struct ConflictResolver {")
        #expect(resolver.otherHunkCount == 0)
        // The rows a hunk shows come from the file's own diff, review threads included.
        let rows = PatchRow.rows(inHunk: 0, of: resolver.diff.rows(for: .unified))
        #expect(rows.first?.isHunkHeader == true)
        #expect(rows.contains {
            if case .thread = $0.content {
                true
            } else {
                false
            }
        })
        #expect(core.additions == 25)
        #expect(core.deletions == 5)
        // Files without a text diff have no hunks but stay in their section.
        let legacy = try #require(outline.section(id: "legacy-clocks"))
        let image = try #require(legacy.files.first { $0.path == "Resources/conflict-banner@2x.png" })
        #expect(image.hunks.isEmpty)
        #expect(image.diff.content.notice != nil)
    }

    @Test func riskNotesSitOnTheSectionTheyConcern() throws {
        let outline = try sampleOutline()
        let core = try #require(outline.section(id: "vector-clocks"))
        #expect(core.risks.count == 2)
        #expect(outline.overviewRisks.isEmpty)
        #expect(outline.sections.dropFirst().allSatisfy { $0.risks.isEmpty })
    }

    @Test func riskNotesSpanningSectionsGoUnderTheOverview() throws {
        let diff = sampleDiff()
        var guide = try #require(SampleGuide.guide(for: diff))
        guide.risks = [
            GuideRisk(note: "Nothing in particular."),
            GuideRisk(note: "Two places.", refs: [
                GuideRiskRef(path: "Sources/Sync/VectorClock.swift"),
                GuideRiskRef(path: "Tests/SyncTests/VectorClockTests.swift"),
            ]),
        ]
        let outline = GuideOutline(guide: guide, diff: diff)
        #expect(outline.overviewRisks.map(\.note) == ["Nothing in particular.", "Two places."])
        #expect(outline.sections.allSatisfy { $0.risks.isEmpty })
    }

    // MARK: Collapsing

    @Test func coreStartsExpandedAndTestsAndGeneratedStartCollapsed() throws {
        let outline = try sampleOutline()
        let expansion = GuideExpansion(outline: outline)
        #expect(expansion.isExpanded("vector-clocks"))
        #expect(!expansion.isExpanded("clock-tests"))
        #expect(!expansion.isExpanded("fixtures"))
        // Supporting sections follow the agent: one open, one collapsed.
        #expect(expansion.isExpanded("legacy-clocks"))
        #expect(!expansion.isExpanded("call-sites"))
    }

    @Test func expandingASectionRevealsItsHunksAndCollapsingHidesThem() throws {
        let outline = try sampleOutline()
        var expansion = GuideExpansion(outline: outline)
        #expect(outline.visibleHunks(in: "clock-tests", expansion: expansion).isEmpty)

        expansion.toggle("clock-tests")

        #expect(outline.visibleHunks(in: "clock-tests", expansion: expansion) == [
            GuideHunkAnchor(path: "Tests/SyncTests/VectorClockTests.swift", hunk: 0),
        ])
        #expect(outline.visibleHunks(in: "vector-clocks", expansion: expansion).count == 3)

        expansion.toggle("vector-clocks")

        #expect(outline.visibleHunks(in: "vector-clocks", expansion: expansion).isEmpty)
    }

    // MARK: Jumping

    @Test func clickingASectionHighlightsItsHunksAndOpensIt() throws {
        let outline = try sampleOutline()
        var expansion = GuideExpansion(outline: outline)
        let focus = GuideFocus.section("call-sites")

        expansion.reveal(focus, in: outline)

        #expect(expansion.isExpanded("call-sites"))
        let highlighted = outline.highlightedHunks(for: focus)
        #expect(highlighted.count == 52)
        #expect(highlighted == Set(outline.visibleHunks(in: "call-sites", expansion: expansion)))
        #expect(outline.scrollID(for: focus) == "guide-section:call-sites")
    }

    @Test func clickingAHunkHighlightsOnlyThatHunk() throws {
        let outline = try sampleOutline()
        var expansion = GuideExpansion(outline: outline)
        let anchor = GuideHunkAnchor(path: "Tests/SyncTests/VectorClockTests.swift", hunk: 0)

        expansion.reveal(.hunk(anchor), in: outline)

        #expect(expansion.isExpanded("clock-tests"))
        #expect(outline.highlightedHunks(for: .hunk(anchor)) == [anchor])
        #expect(outline.scrollID(for: .hunk(anchor)) == anchor.scrollID)
        let missing = GuideHunkAnchor(path: "Tests/SyncTests/VectorClockTests.swift", hunk: 7)
        #expect(outline.highlightedHunks(for: .hunk(missing)).isEmpty)
        #expect(outline.scrollID(for: .hunk(missing)) == nil)
    }

    // MARK: Grouped diff

    @Test func groupedDiffListsTheGuideSectionsNotAFlatFileList() throws {
        let diff = sampleDiff()
        let outline = try sampleOutline()

        let groups = outline.diffGroups

        #expect(groups.map(\.id) == outline.sections.map(\.id))
        #expect(groups.map(\.title) == outline.sections.map(\.title))
        #expect(groups.map(\.kind) == outline.sections.map(\.kind))
        for (group, section) in zip(groups, outline.sections) {
            #expect(group.files.map(\.id) == section.files.map(\.path))
        }
        #expect(groups.reduce(0) { $0 + $1.files.count } == diff.files.count)
        // Not the diff's own file order: the core files lead.
        #expect(groups.flatMap(\.files).map(\.id) != diff.files.map(\.id))
        #expect(groups.first?.files.first?.id == "Sources/Sync/VectorClock.swift")
    }

    @Test func filesPushedAfterTheGuideWasMadeGetTheirOwnGroup() throws {
        let diff = sampleDiff()
        let guide = try #require(SampleGuide.guide(for: diff))
        var snapshot = SamplePullRequest.snapshot()
        snapshot.files.append(PullRequestFile(
            filename: "Sources/Sync/Late.swift",
            status: "added",
            additions: 1,
            deletions: 0,
            patch: "@@ -0,0 +1 @@\n+let late = true\n"
        ))
        snapshot.files.removeAll { $0.filename == "Tests/Fixtures/conflicts.json" }

        let outline = GuideOutline(guide: guide, diff: PullRequestDiff(snapshot))

        #expect(outline.unguidedFiles.map(\.id) == ["Sources/Sync/Late.swift"])
        #expect(outline.section(id: "fixtures")?.files.isEmpty == true)
        let last = try #require(outline.diffGroups.last)
        #expect(last.id == GuideDiffGroup.unguidedID)
        #expect(last.kind == nil)
        #expect(last.files.map(\.id) == ["Sources/Sync/Late.swift"])
    }

    @Test func hunksTheGuideSkipsAreCountedForTheDiffTab() throws {
        let diff = sampleDiff()
        var guide = try #require(SampleGuide.guide(for: diff))
        let core = try #require(guide.sections.firstIndex { $0.id == "vector-clocks" })
        let resolver = try #require(guide.sections[core].files
            .firstIndex { $0.path.hasSuffix("ConflictResolver.swift") })
        guide.sections[core].files[resolver].hunks.removeLast()

        let outline = GuideOutline(guide: guide, diff: diff)

        let file = try #require(outline.section(id: "vector-clocks")?.files.last)
        #expect(file.hunks.map(\.id) == [0])
        #expect(file.otherHunkCount == 1)
    }
}
