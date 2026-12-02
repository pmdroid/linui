import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

struct PullRequestDiffList: View {
    var diff: PullRequestDiff
    var model: PullRequestReviewModel
    @Binding var layout: DiffLayout
    var suggestion: ReviewSuggestionModel
    var jump: SuggestedReviewComment?
    var filterFocused: FocusState<Bool>.Binding
    var diffClient: PullRequestDiffClient?
    @State private var hunkIndex: Int?
    var files: [PullRequestFileDiff]
    var collapseAll: Int
    @Binding var selection: PullRequestFileDiff.ID?
    /// Explicit expansion choices for this diff.
    @State private var expansion: [String: Bool] = [:]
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
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(files) { file in
                        fileSection(file, palette: palette)
                    }
                    if !diff.otherThreads.isEmpty {
                        otherThreads
                    }
                }
                .padding(.bottom, 24)
            }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(characters: CharacterSet(charactersIn: "jknpvcu/")) { press in
                handle(press.characters, proxy: proxy)
            }
            .onChange(of: jump) { _, comment in
                guard let comment, let file = files.first(where: { $0.id == comment.path }) else { return }
                selection = file.id
                expand(file)
                guard let row = file.rows(for: layout).first(where: { anchors($0).contains(comment.anchor) })
                else { return }
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(rowID(file, row), anchor: .center)
                }
            }
            .onChange(of: selection) { _, fileID in
                guard let fileID else {
                    return
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(fileID, anchor: .top)
                }
            }
            .onChange(of: collapseAll) { _, _ in
                expansion = Dictionary(uniqueKeysWithValues: files.map { ($0.id, false) })
            }
            .onChange(of: model.viewed) { previous, current in
                let changed = previous.symmetricDifference(current)
                for file in diff.files where changed.contains(file.viewedKey) {
                    expansion[file.id] = nil
                }
            }
            .onChange(of: diff.metadata.headSHA) {
                expansion.removeAll()
                hunkIndex = nil
            }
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

    private func handle(_ key: String, proxy: ScrollViewProxy) -> KeyPress.Result {
        let file = files.first { $0.id == selection } ?? files.first
        switch key {
        case "j", "k":
            return stepFile(forward: key == "j", proxy: proxy)
        case "n", "p":
            guard let file else { return .ignored }
            return stepHunk(in: file, forward: key == "n", proxy: proxy)
        case "v":
            guard let file else { return .ignored }
            expansion[file.id] = nil
            model.setViewed(!model.isViewed(file), for: file)
        case "c":
            return comment(in: file)
        case "u":
            layout = layout == .unified ? .split : .unified
        case "/":
            filterFocused.wrappedValue = true
        default:
            return .ignored
        }
        return .handled
    }

    private func comment(in file: PullRequestFileDiff?) -> KeyPress.Result {
        guard let file, let composer, !file.content.hunks.isEmpty else { return .ignored }
        let index = min(hunkIndex ?? 0, file.content.hunks.count - 1)
        guard let line = file.content.hunks[index].lines.first else { return .ignored }
        expand(file)
        composer.startComment(on: line, in: .unified, path: file.id)
        return .handled
    }

    private func stepFile(forward: Bool, proxy: ScrollViewProxy) -> KeyPress.Result {
        let offset = selection.flatMap { selected in files.firstIndex { $0.id == selected } }
        guard let index = ReviewNavigation.step(from: offset, count: files.count, forward: forward)
        else { return .ignored }
        let file = files[index]
        selection = file.id
        hunkIndex = nil
        proxy.scrollTo(file.id, anchor: .top)
        return .handled
    }

    private func stepHunk(in file: PullRequestFileDiff, forward: Bool, proxy: ScrollViewProxy) -> KeyPress
        .Result
    {
        let headers = file.rows(for: layout).filter(\.isHunkHeader)
        guard let index = ReviewNavigation.step(from: hunkIndex, count: headers.count, forward: forward)
        else { return .ignored }
        hunkIndex = index
        expand(file)
        Task { @MainActor in
            await Task.yield()
            proxy.scrollTo(rowID(file, headers[index]), anchor: .top)
        }
        return .handled
    }

    private func expand(_ file: PullRequestFileDiff) {
        expansion[file.id] = true
    }

    private func rowID(_ file: PullRequestFileDiff, _ row: PatchRow) -> String {
        "\(file.id):\(row.id)"
    }

    private func anchors(_ row: PatchRow) -> [PatchAnchor] {
        switch row.content {
        case let .line(line): line.anchors
        case let .pair(left, right): (left?.anchors ?? []) + (right?.anchors ?? [])
        default: []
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
        expansion[file.id] ?? defaultExpanded(file)
    }

    private func defaultExpanded(_ file: PullRequestFileDiff) -> Bool {
        !model.isViewed(file) && file.file.additions + file.file.deletions <= 2000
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
                expansion[file.id] = !isExpanded(file)
            } label: {
                Image(systemName: isExpanded(file) ? "chevron.down" : "chevron.right")
                    .frame(width: 14)
            }
            .buttonStyle(.borderless)
            .help(isExpanded(file) ? "Collapse file" : "Expand file")
            Image(systemName: FileStatusStyle.symbol(file.file.status))
                .foregroundStyle(FileStatusStyle.color(file.file.status))
            fileTitle(file.file)
            if !isExpanded(file), file.file.additions + file.file.deletions > 2000 {
                Button("Load diff") { expand(file) }
                    .buttonStyle(.borderless)
            }
            Spacer(minLength: 8)
            DiffStat(additions: file.file.additions, deletions: file.file.deletions)
            Toggle("Viewed", isOn: Binding(
                get: { model.isViewed(file) },
                set: { isViewed in
                    expansion[file.id] = nil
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
            if row.isHunkHeader, let diffClient, let sha = diff.metadata.headSHA,
               let hunk = file.content.hunks.first(where: { row.id == "h\($0.id)" }),
               let gap = HunkContextGap(before: hunk, in: file.content.hunks)
            {
                ReviewHunkContext(
                    range: gap.lines,
                    ref: diff.ref,
                    path: file.id,
                    sha: sha,
                    client: diffClient
                )
                .id(sha)
            }
            PatchRowView(
                row: row,
                path: file.file.filename,
                palette: palette,
                highlighted: source.highlighted(row, in: colors)
            )
            .equatable()
            .id(rowID(file, row))
            let marks = anchors(row)
            if !marks.isEmpty {
                ForEach(suggestion.visibleComments.filter {
                    $0.path == file.id && marks.contains($0.anchor) && suggestion.state(of: $0.id) == .pending
                }) { comment in
                    SuggestedCommentRow(comment: comment, model: suggestion, showInDiff: nil)
                        .padding(.leading, 32)
                }
            }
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
