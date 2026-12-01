import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// The Guide as one scrolling story: the overview, then each section as a
/// collapsible group with its title, explanation, risk notes and its hunks
/// inline. Core starts open; tests and generated files start collapsed.
///
/// Clicking a section's title, or a hunk's header, scrolls to it and
/// highlights its hunks. Hunks are `PatchRowView` rows, so review threads,
/// drafts and the comment button work as in the Diff tab.
///
/// The stack is lazy: each section header, file header and hunk is its own
/// item, so a collapsed 50-file group costs nothing and an open one only
/// builds what is on screen.
struct GuideOutlineView: View {
    var outline: GuideOutline
    var diff: PullRequestDiff
    var layout: DiffLayout
    var showInDiff: (PullRequestFileDiff.ID) -> Void

    @State private var expansion: GuideExpansion
    @State private var focus: GuideFocus?
    @State private var highlights: [PullRequestFileDiff.ID: FileHighlight] = [:]
    @Environment(\.highlightCache) private var highlightCache
    @Environment(\.colorScheme) private var colorScheme
    @Environment(PullRequestReviewComposer.self) private var composer: PullRequestReviewComposer?

    init(
        outline: GuideOutline,
        diff: PullRequestDiff,
        layout: DiffLayout,
        showInDiff: @escaping (PullRequestFileDiff.ID) -> Void
    ) {
        self.outline = outline
        self.diff = diff
        self.layout = layout
        self.showInDiff = showInDiff
        _expansion = State(initialValue: GuideExpansion(outline: outline))
    }

    var body: some View {
        let palette = HighlightPalette.palette(for: colorScheme)
        let highlighted = outline.highlightedHunks(for: focus)
        return ScrollViewReader { proxy in
            ScrollView([.vertical]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    overview { jump(to: $0, proxy: proxy) }
                    ForEach(outline.sections) { (section: GuideOutline.Section) in
                        sectionItems(section, palette: palette, highlighted: highlighted, proxy: proxy)
                    }
                    if !outline.unguidedFiles.isEmpty {
                        unguidedNote
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
    }

    // MARK: Overview

    private func overview(jump: @escaping (GuideFocus) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("OVERVIEW")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(outline.overview)
                .font(.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(outline.overviewRisks.enumerated()), id: \.offset) { _, risk in
                GuideRiskNote(risk: risk, outline: outline, jump: jump)
            }
        }
        .padding(.bottom, 12)
    }

    // MARK: Sections

    @ViewBuilder
    private func sectionItems(
        _ section: GuideOutline.Section,
        palette: HighlightPalette,
        highlighted: Set<GuideHunkAnchor>,
        proxy: ScrollViewProxy
    ) -> some View {
        let isExpanded = expansion.isExpanded(section.id)
        let isFocused = focus.flatMap(outline.sectionID(for:)) == section.id
        GuideSectionHeader(
            section: section,
            isExpanded: isExpanded,
            isFocused: isFocused,
            toggle: {
                withAnimation(.easeInOut(duration: 0.15)) {
                    expansion.toggle(section.id)
                }
            },
            select: {
                jump(to: .section(section.id), proxy: proxy)
            }
        )
        .id(section.scrollID)
        .padding(.top, 8)
        if isExpanded {
            ForEach(section.risks.indices, id: \.self) { index in
                GuideRiskNote(risk: section.risks[index], outline: outline) { jump(to: $0, proxy: proxy) }
                    .guideSectionBody(isFocused: isFocused)
            }
            ForEach(section.files) { (file: GuideOutline.File) in
                fileItems(
                    file,
                    palette: palette,
                    highlighted: highlighted,
                    isFocused: isFocused,
                    proxy: proxy
                )
            }
        }
    }

    @ViewBuilder
    private func fileItems(
        _ file: GuideOutline.File,
        palette: HighlightPalette,
        highlighted: Set<GuideHunkAnchor>,
        isFocused: Bool,
        proxy: ScrollViewProxy
    ) -> some View {
        GuideFileHeader(file: file, showInDiff: { showInDiff(file.id) })
            .guideSectionBody(isFocused: isFocused)
            .task(id: diff.highlightKey(for: file.diff)) {
                await highlight(file.diff)
            }
        let fileRows = rows(file.diff)
        let colors = finishedHighlight(for: file.diff)
        ForEach(file.hunks) { (hunk: GuideHunkRef) in
            let anchor = GuideHunkAnchor(path: file.path, hunk: hunk.id)
            GuideHunkView(
                hunk: hunk,
                rows: PatchRow.rows(inHunk: hunk.id, of: fileRows),
                path: file.path,
                source: file.diff.highlightSource,
                colors: colors,
                palette: palette,
                isHighlighted: highlighted.contains(anchor),
                select: { jump(to: .hunk(anchor), proxy: proxy) }
            )
            .id(anchor.scrollID)
            .guideSectionBody(isFocused: isFocused)
        }
        if file.otherHunkCount > 0 {
            Button {
                showInDiff(file.id)
            } label: {
                Text(file.otherHunkCount == 1
                    ? "1 more hunk in this file · Show in Diff"
                    : "\(file.otherHunkCount) more hunks in this file · Show in Diff")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .padding(.bottom, 6)
            .guideSectionBody(isFocused: isFocused)
        }
    }

    private var unguidedNote: some View {
        let count = outline.unguidedFiles.count
        return HStack(spacing: 8) {
            Label(
                count == 1
                    ? "1 file changed after this guide was made."
                    : "\(count) files changed after this guide was made.",
                systemImage: "clock.arrow.circlepath"
            )
            .foregroundStyle(.secondary)
            if let first = outline.unguidedFiles.first {
                Button("Show in Diff") {
                    showInDiff(first.id)
                }
                .buttonStyle(.borderless)
            }
        }
        .font(.caption)
        .padding(.top, 14)
    }

    // MARK: Jumping

    /// Opens the section, highlights the hunks and scrolls to them once the
    /// opened section's items exist.
    private func jump(to target: GuideFocus, proxy: ScrollViewProxy) {
        expansion.reveal(target, in: outline)
        focus = target
        guard let scrollID = outline.scrollID(for: target) else {
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(scrollID, anchor: .top)
            }
        }
    }

    // MARK: Rows and highlighting

    /// The file's rows with this review's pending comments placed in them.
    private func rows(_ file: PullRequestFileDiff) -> [PatchRow] {
        guard let composer else {
            return file.rows(for: layout)
        }
        let path = file.file.filename
        return file.rows(
            for: layout,
            drafts: composer.comments(in: path),
            composing: composer.editingAnchor(in: path)
        )
    }

    private func highlight(_ file: PullRequestFileDiff) async {
        let source = file.highlightSource
        guard !source.isEmpty else {
            return
        }
        let key = diff.highlightKey(for: file)
        let result = await highlightCache.highlight(source.lines, for: key)
        let finished = FileHighlight(key: key, diff: result)
        guard !Task.isCancelled, highlights[file.id] != finished else {
            return
        }
        highlights[file.id] = finished
    }

    private func finishedHighlight(for file: PullRequestFileDiff) -> HighlightedDiff? {
        guard let entry = highlights[file.id], entry.key == diff.highlightKey(for: file) else {
            return nil
        }
        return entry.diff
    }
}

private extension View {
    /// Indents an open section's items under its header, with a rule on the
    /// leading edge that turns accent while the section is highlighted.
    func guideSectionBody(isFocused: Bool) -> some View {
        padding(.leading, 16)
            .padding(.top, 6)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(isFocused ? LinUITheme.accent : LinUITheme.hairline)
                    .frame(width: 2)
                    .padding(.leading, 5)
            }
    }
}
