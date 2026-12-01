import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// Every file's diff in one scroll view: in the Guide's sections when
/// `groups` is set (the Diff tab's Grouped view), in the pull request's
/// file order otherwise.
///
/// The stack is lazy all the way down: each patch line and each review
/// thread is its own row, so a pull request with hundreds of files and long
/// patches only builds the rows on screen. Files marked as viewed collapse
/// to their header, as on GitHub. Selecting a file in the list scrolls to it.
///
/// Syntax colors come from `HighlightCache`. When a file's header appears
/// and the file is expanded, its patch is highlighted off the main thread
/// once per file and revision (`"\(baseSHA)...\(headSHA)"`). Rows show
/// plain text until then. Rows and threads keep their place: each row only
/// looks up its colored line by `PatchLine.id`.
struct PullRequestDiffList: View {
    var diff: PullRequestDiff
    var model: PullRequestReviewModel
    var layout: DiffLayout
    @Binding var selection: PullRequestFileDiff.ID?
    /// The Guide's sections, each with its files, in the Guide's order.
    var groups: [GuideDiffGroup]?
    /// Why the Grouped view lists files by path for now.
    var groupingUnavailable: String?

    /// Files expanded although viewed, or collapsed although not viewed.
    @State private var toggledFiles: Set<String> = []
    /// Finished highlighting passes, by file. Each is checked against the
    /// file's current key before use, so a reload never shows stale colors.
    @State private var highlights: [PullRequestFileDiff.ID: FileHighlight] = [:]
    @Environment(\.highlightCache) private var highlightCache
    @Environment(\.colorScheme) private var colorScheme
    @Environment(PullRequestReviewComposer.self) private var composer: PullRequestReviewComposer?

    var body: some View {
        let palette = HighlightPalette.palette(for: colorScheme)
        return ScrollViewReader { proxy in
            ScrollView([.vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if let groupingUnavailable {
                        GroupingNote(text: groupingUnavailable)
                    }
                    if let groups {
                        ForEach(groups) { (group: GuideDiffGroup) in
                            DiffGroupHeader(group: group)
                            ForEach(group.files) { file in
                                fileSection(file, palette: palette)
                            }
                        }
                    } else {
                        ForEach(diff.files) { file in
                            fileSection(file, palette: palette)
                        }
                    }
                    if !diff.otherThreads.isEmpty {
                        otherThreads
                    }
                }
                .padding(.bottom, 24)
            }
            .onChange(of: selection) { _, fileID in
                guard let fileID else {
                    return
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(fileID, anchor: .top)
                }
            }
            // Show in Diff from the Guide opens this tab with a file selected.
            .onAppear {
                guard let fileID = selection else {
                    return
                }
                Task { @MainActor in
                    // Let the files lay out before scrolling to one.
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo(fileID, anchor: .top)
                }
            }
        }
    }

    private func fileSection(_ file: PullRequestFileDiff, palette: HighlightPalette) -> some View {
        Section {
            if isExpanded(file) {
                fileContent(file, palette: palette)
            }
        } header: {
            header(file)
                .id(file.id)
                .task(id: highlightRequest(file)) {
                    await highlight(file)
                }
        }
    }

    private func isExpanded(_ file: PullRequestFileDiff) -> Bool {
        model.isViewed(file) == toggledFiles.contains(file.id)
    }

    private func highlightRequest(_ file: PullRequestFileDiff) -> HighlightRequest {
        HighlightRequest(key: diff.highlightKey(for: file), isExpanded: isExpanded(file))
    }

    /// Highlights an expanded file's patch. A cached result comes back at
    /// once; otherwise the cache lexes it on a background task, which keeps
    /// running if the header scrolls away so the next visit is instant.
    private func highlight(_ file: PullRequestFileDiff) async {
        let source = file.highlightSource
        guard isExpanded(file), !source.isEmpty else {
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

    /// The finished highlighting for `file` at the diff's current revision.
    private func finishedHighlight(for file: PullRequestFileDiff) -> HighlightedDiff? {
        guard let entry = highlights[file.id], entry.key == diff.highlightKey(for: file) else {
            return nil
        }
        return entry.diff
    }

    private func header(_ file: PullRequestFileDiff) -> some View {
        HStack(spacing: 8) {
            Button {
                if toggledFiles.contains(file.id) {
                    toggledFiles.remove(file.id)
                } else {
                    toggledFiles.insert(file.id)
                }
            } label: {
                Image(systemName: isExpanded(file) ? "chevron.down" : "chevron.right")
                    .frame(width: 14)
            }
            .buttonStyle(.borderless)
            .help(isExpanded(file) ? "Collapse file" : "Expand file")
            Image(systemName: FileStatusStyle.symbol(file.file.status))
                .foregroundStyle(FileStatusStyle.color(file.file.status))
            fileTitle(file.file)
            Spacer(minLength: 8)
            DiffStat(additions: file.file.additions, deletions: file.file.deletions)
            Toggle("Viewed", isOn: Binding(
                get: { model.isViewed(file) },
                set: { isViewed in
                    toggledFiles.remove(file.id)
                    model.setViewed(isViewed, for: file)
                }
            ))
            .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(LinUITheme.window)
        .overlay(alignment: .bottom) {
            Rectangle().fill(LinUITheme.hairline).frame(height: 1)
        }
    }

    private func fileTitle(_ file: PullRequestFile) -> some View {
        HStack(spacing: 4) {
            if let previous = file.previousFilename, previous != file.filename {
                Text(previous)
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(file.filename)
        }
        .font(.system(size: 12, weight: .medium, design: .monospaced))
        .lineLimit(1)
        .truncationMode(.head)
        .textSelection(.enabled)
    }

    /// Rows only, no wrapping container, so the lazy stack sees each one.
    @ViewBuilder
    private func fileContent(_ file: PullRequestFileDiff, palette: HighlightPalette) -> some View {
        let colors = finishedHighlight(for: file)
        let source = file.highlightSource
        if let notice = file.content.notice {
            Text(notice)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        ForEach(file.fileThreads) { thread in
            ReviewThreadCard(thread: thread, caption: fileThreadCaption(thread))
        }
        ForEach(rows(file)) { row in
            PatchRowView(
                row: row,
                path: file.file.filename,
                palette: palette,
                highlighted: source.highlighted(row, in: colors)
            )
            .equatable()
        }
        if !file.outdatedThreads.isEmpty {
            OutdatedThreads(threads: file.outdatedThreads)
        }
    }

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

    private func fileThreadCaption(_ thread: ReviewThread) -> String {
        if thread.root.isFileLevel {
            return "Comment on the file"
        }
        if let line = thread.root.line {
            return "Comment on line \(line), outside the lines shown here"
        }
        return "Comment"
    }

    private var otherThreads: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Comments on files not listed")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 16)
            ForEach(diff.otherThreads) { thread in
                ReviewThreadCard(thread: thread, caption: thread.path)
            }
        }
    }
}

struct HighlightRequest: Hashable {
    var key: HighlightKey
    var isExpanded: Bool
}

/// A finished highlighting pass for one file, and the revision it is for.
struct FileHighlight: Equatable {
    var key: HighlightKey
    var diff: HighlightedDiff
}

/// A Guide section's title above its files in the Grouped diff.
private struct DiffGroupHeader: View {
    var group: GuideDiffGroup

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            GuideKindLabel(kind: group.kind)
            Text(group.title)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(group.files.count == 1 ? "1 file" : "\(group.files.count) files")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            DiffStat(additions: group.additions, deletions: group.deletions)
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Why Grouped shows files by path.
private struct GroupingNote: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "rectangle.3.group")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Threads on code that has changed since, behind a disclosure, as GitHub
/// shows them.
private struct OutdatedThreads: View {
    var threads: [ReviewThread]
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(threads) { thread in
                ReviewThreadCard(thread: thread, caption: caption(thread))
            }
        } label: {
            Text(threads.count == 1 ? "1 outdated thread" : "\(threads.count) outdated threads")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func caption(_ thread: ReviewThread) -> String {
        thread.root.originalLine.map { "Outdated · was on line \($0)" } ?? "Outdated"
    }
}
