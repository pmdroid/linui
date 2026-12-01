import Foundation
import GitHubAPI

/// One hunk in the Guide tab, by file and `PatchHunk.id`. Clicking it, or a
/// risk note that points at it, scrolls to it and highlights it.
public struct GuideHunkAnchor: Hashable, Sendable {
    public var path: String
    public var hunk: Int

    public init(path: String, hunk: Int) {
        self.path = path
        self.hunk = hunk
    }

    /// The Guide tab's scroll target for this hunk.
    public var scrollID: String {
        "guide-hunk:\(path)#\(hunk)"
    }
}

/// What the Guide tab jumps to and highlights: a whole section, or one hunk.
public enum GuideFocus: Hashable, Sendable {
    case section(String)
    case hunk(GuideHunkAnchor)
}

/// A Guide laid over the loaded diff, ready for the Guide tab: each section
/// with its files' parsed diffs and the hunks to show inline, the risk notes
/// placed on the section they concern, and the same sections for the Diff
/// tab's Grouped view.
///
/// Sections keep the Guide's order, which `GuideValidator` sorts by kind:
/// core, supporting, tests, config, generated.
public struct GuideOutline: Equatable, Sendable {
    /// A changed file in a section.
    public struct File: Equatable, Sendable, Identifiable {
        public var diff: PullRequestFileDiff
        /// The hunks shown inline, in the Guide's reading order.
        public var hunks: [GuideHunkRef]
        /// Hunks of the file the Guide leaves out; the Diff tab has them.
        public var otherHunkCount: Int

        public var id: String {
            diff.id
        }

        public var path: String {
            diff.file.filename
        }

        public var anchors: [GuideHunkAnchor] {
            hunks.map { GuideHunkAnchor(path: path, hunk: $0.id) }
        }
    }

    /// One collapsible group.
    public struct Section: Equatable, Sendable, Identifiable {
        public var section: GuideSection
        public var files: [File]
        /// Risk notes that concern only this section's files.
        public var risks: [GuideRisk]

        public var id: String {
            section.id
        }

        public var kind: GuideSectionKind {
            section.kind
        }

        public var title: String {
            section.title
        }

        public var explanation: String {
            section.explanation
        }

        public var collapsedByDefault: Bool {
            section.collapsedByDefault
        }

        /// Every hunk the section shows inline, file by file.
        public var anchors: [GuideHunkAnchor] {
            files.flatMap(\.anchors)
        }

        public var additions: Int {
            files.reduce(0) { $0 + $1.diff.file.additions }
        }

        public var deletions: Int {
            files.reduce(0) { $0 + $1.diff.file.deletions }
        }

        /// The Guide tab's scroll target for the section's header.
        public var scrollID: String {
            "guide-section:\(id)"
        }
    }

    public var overview: String
    public var sections: [Section]
    /// Risk notes that point at no file, or at files in several sections.
    /// The Guide tab shows them under the overview.
    public var overviewRisks: [GuideRisk]
    /// Changed files the Guide doesn't cover, in diff order. Only a Guide
    /// made for an older push of the pull request leaves any.
    public var unguidedFiles: [PullRequestFileDiff]

    public init(guide: Guide, diff: PullRequestDiff) {
        let byPath = Dictionary(diff.files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        overview = guide.overview
        sections = guide.sections.map { section in
            Section(
                section: section,
                files: section.files.compactMap { ref in
                    byPath[ref.path].map { Self.file(ref, diff: $0) }
                },
                risks: []
            )
        }
        let guided = Set(sections.flatMap { $0.files.map(\.id) })
        unguidedFiles = diff.files.filter { !guided.contains($0.id) }
        overviewRisks = []
        for risk in guide.risks {
            let owners = Set(risk.refs.compactMap { ref in sections.firstIndex { $0.owns(ref.path) } })
            if owners.count == 1, let index = owners.first {
                sections[index].risks.append(risk)
            } else {
                overviewRisks.append(risk)
            }
        }
    }

    /// The Guide's hunk refs that still exist in the file, or all of its
    /// hunks when the Guide named none.
    private static func file(_ ref: GuideFileRef, diff: PullRequestFileDiff) -> File {
        let hunks = diff.content.hunks
        let ids = Set(hunks.map(\.id))
        let shown = ref.hunks.isEmpty ? hunks.map(Self.ref) : ref.hunks.filter { ids.contains($0.id) }
        return File(diff: diff, hunks: shown, otherHunkCount: hunks.count - shown.count)
    }

    private static func ref(_ hunk: PatchHunk) -> GuideHunkRef {
        GuideHunkRef(
            id: hunk.id,
            header: hunk.header,
            oldLines: GuideLineRange(start: hunk.oldStart, count: hunk.oldCount),
            newLines: GuideLineRange(start: hunk.newStart, count: hunk.newCount)
        )
    }

    public func section(id: String) -> Section? {
        sections.first { $0.id == id }
    }

    /// The section that owns `path`.
    public func section(containing path: String) -> Section? {
        sections.first { $0.owns(path) }
    }

    // MARK: Focus

    /// The section a focus is in.
    public func sectionID(for focus: GuideFocus) -> String? {
        switch focus {
        case let .section(id):
            section(id: id)?.id
        case let .hunk(anchor):
            section(containing: anchor.path)?.id
        }
    }

    /// The hunks a focus highlights: all of a section's, or the one hunk.
    public func highlightedHunks(for focus: GuideFocus?) -> Set<GuideHunkAnchor> {
        switch focus {
        case nil:
            []
        case let .section(id):
            Set(section(id: id)?.anchors ?? [])
        case let .hunk(anchor):
            section(containing: anchor.path)?.anchors.contains(anchor) == true ? [anchor] : []
        }
    }

    /// Where the Guide tab scrolls for a focus: the section's header, so its
    /// title and explanation show above the highlighted hunks, or the hunk.
    public func scrollID(for focus: GuideFocus) -> String? {
        switch focus {
        case let .section(id):
            section(id: id)?.scrollID
        case let .hunk(anchor):
            highlightedHunks(for: focus).isEmpty ? nil : anchor.scrollID
        }
    }

    /// The hunks the Guide tab shows for a section: its inline hunks while
    /// it is expanded, none while it is collapsed.
    public func visibleHunks(in sectionID: String, expansion: GuideExpansion) -> [GuideHunkAnchor] {
        guard expansion.isExpanded(sectionID) else {
            return []
        }
        return section(id: sectionID)?.anchors ?? []
    }

    // MARK: Diff tab

    /// The Diff tab's Grouped view: the Guide's sections in the same order
    /// with the same files, then any files the Guide doesn't cover.
    public var diffGroups: [GuideDiffGroup] {
        var groups = sections.map { section in
            GuideDiffGroup(
                id: section.id,
                kind: section.kind,
                title: section.title,
                files: section.files.map(\.diff)
            )
        }
        if !unguidedFiles.isEmpty {
            groups.append(GuideDiffGroup(
                id: GuideDiffGroup.unguidedID,
                kind: nil,
                title: "Not in the guide",
                files: unguidedFiles
            ))
        }
        return groups
    }
}

extension GuideOutline.Section {
    func owns(_ path: String) -> Bool {
        files.contains { $0.path == path }
    }
}

/// One group of files in the Diff tab's Grouped view.
public struct GuideDiffGroup: Equatable, Sendable, Identifiable {
    /// The id of the group of files changed after the Guide was made.
    public static let unguidedID = "linui-unguided"

    /// The Guide section's id, or `unguidedID`.
    public var id: String
    /// Nil for files the Guide doesn't cover.
    public var kind: GuideSectionKind?
    public var title: String
    public var files: [PullRequestFileDiff]

    public init(id: String, kind: GuideSectionKind?, title: String, files: [PullRequestFileDiff]) {
        self.id = id
        self.kind = kind
        self.title = title
        self.files = files
    }

    public var additions: Int {
        files.reduce(0) { $0 + $1.file.additions }
    }

    public var deletions: Int {
        files.reduce(0) { $0 + $1.file.deletions }
    }
}

/// Which Guide sections are open. Each starts as the Guide says
/// (`collapsedByDefault`): core open, tests and generated files collapsed,
/// the rest as the agent chose.
public struct GuideExpansion: Equatable, Sendable {
    public private(set) var expandedIDs: Set<String>

    public init(outline: GuideOutline) {
        expandedIDs = Set(outline.sections.filter { !$0.collapsedByDefault }.map(\.id))
    }

    public func isExpanded(_ sectionID: String) -> Bool {
        expandedIDs.contains(sectionID)
    }

    public mutating func toggle(_ sectionID: String) {
        if expandedIDs.remove(sectionID) == nil {
            expandedIDs.insert(sectionID)
        }
    }

    public mutating func expand(_ sectionID: String) {
        expandedIDs.insert(sectionID)
    }

    public mutating func collapse(_ sectionID: String) {
        expandedIDs.remove(sectionID)
    }

    /// Opens the section a focus is in, so its hunks can be scrolled to.
    public mutating func reveal(_ focus: GuideFocus, in outline: GuideOutline) {
        if let id = outline.sectionID(for: focus) {
            expand(id)
        }
    }
}
