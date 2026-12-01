import GitHubAPI
import LinUICore
import SwiftUI

/// One row of a file diff: a hunk header, a unified line, a split pair, a
/// review thread under its line, or a pending comment and its editor.
///
/// Source lines take their syntax colors from `highlighted`, keyed by
/// `PatchLine.id`. Until the file's highlighting pass finishes the map is
/// empty and the row shows plain text in the palette's text color, so
/// scrolling never waits on the lexer. Equatable, so a row is only redrawn
/// when its line, its colors or the appearance change.
///
/// With a review composer in the environment, each line has a comment
/// button in its gutter. It shows on hover on macOS, and always on iOS.
struct PatchRowView: View, Equatable {
    var row: PatchRow
    /// The file the row belongs to, for new comments.
    var path: String
    var palette: HighlightPalette
    var highlighted: [PatchLine.ID: HighlightedLine] = [:]

    @Environment(PullRequestReviewComposer.self) private var composer: PullRequestReviewComposer?
    @State private var isHovered = false

    /// Hover state and the composer are left out: hovering redraws the row
    /// through its own state, and the composer is one object per window.
    /// Nonisolated like a synthesized `==`: it reads only Sendable stored
    /// values, and `Equatable` doesn't run on the main actor.
    nonisolated static func == (lhs: PatchRowView, rhs: PatchRowView) -> Bool {
        lhs.row == rhs.row && lhs.path == rhs.path && lhs.palette == rhs.palette
            && lhs.highlighted == rhs.highlighted
    }

    var body: some View {
        switch row.content {
        case let .hunk(header):
            Text(header)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color(syntax: palette.hunkHeader))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(syntax: palette.hunkHeaderBackground))
        case let .line(line):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                CommentGutter(isHovered: isHovered, action: commentAction(line, column: .unified))
                LineNumber(value: line.oldLine)
                LineNumber(value: line.newLine)
                PatchLineText(line: line, highlighted: highlighted[line.id], palette: palette)
            }
            .background(PatchColors.background(line.kind, palette: palette))
            .onHover { isHovered = $0 }
        case let .pair(left, right):
            HStack(alignment: .top, spacing: 0) {
                half(left, number: left?.oldLine, column: .left)
                Rectangle().fill(LinUITheme.hairline).frame(width: 1)
                half(right, number: right?.newLine, column: .right)
            }
            .onHover { isHovered = $0 }
        case let .thread(thread):
            ReviewThreadCard(thread: thread, caption: nil)
        case let .draft(draft):
            DraftCommentRow(draft: draft)
        case let .composer(anchor):
            NewCommentRow(path: path, anchor: anchor)
        }
    }

    private func half(_ line: PatchLine?, number: Int?, column: DiffColumn) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            CommentGutter(isHovered: isHovered, action: line.flatMap { commentAction($0, column: column) })
            LineNumber(value: number)
            if let line {
                PatchLineText(line: line, highlighted: highlighted[line.id], palette: palette)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(line.map { PatchColors.background($0.kind, palette: palette) } ?? PatchColors.filler)
    }

    /// Opens the comment editor under this line, for the side `column`
    /// stands for. Nil without a composer, or on a half the line isn't on.
    private func commentAction(_ line: PatchLine, column: DiffColumn) -> (() -> Void)? {
        guard let composer, line.commentAnchor(in: column) != nil else {
            return nil
        }
        return {
            composer.startComment(on: line, in: column, path: path)
        }
    }
}

/// The "+" button at the start of a diff line.
private struct CommentGutter: View {
    var isHovered: Bool
    var action: (() -> Void)?

    #if os(iOS)
        private let restingOpacity = 0.35
    #else
        private let restingOpacity = 0.0
    #endif

    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    Image(systemName: "plus.bubble.fill")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(LinUITheme.accent)
                .opacity(isHovered ? 1 : restingOpacity)
                .help("Comment on this line")
                .accessibilityLabel("Comment on this line")
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .frame(width: 18)
    }
}

private struct LineNumber: View {
    var value: Int?

    var body: some View {
        Text(value.map(String.init) ?? "")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.tertiary)
            .frame(width: 44, alignment: .trailing)
            .padding(.trailing, 6)
    }
}

private struct PatchLineText: View {
    var line: PatchLine
    var highlighted: HighlightedLine?
    var palette: HighlightPalette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(marker)
                .foregroundStyle(PatchColors.marker(line.kind))
                .frame(width: 14, alignment: .leading)
            Text(source)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if line.noNewlineAtEnd {
                Image(systemName: "nosign")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                    .help("No newline at end of file")
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1)
        .padding(.trailing, 8)
    }

    /// The colored line, or the plain text until highlighting finishes. An
    /// empty line keeps one space so the row keeps its height.
    private var source: AttributedString {
        if line.text.isEmpty {
            return AttributedString(" ")
        }
        return palette.attributed(highlighted ?? .plain(line.text))
    }

    private var marker: String {
        switch line.kind {
        case .addition: "+"
        case .deletion: "-"
        case .context: " "
        }
    }
}

enum PatchColors {
    static let filler = Color.white.opacity(0.02)

    /// Row tints from the highlight palette, whose token colors are checked
    /// for contrast against exactly these backgrounds in light and dark mode.
    /// The dark context background is the pane's own (`LinUITheme.detail`).
    static func background(_ kind: PatchLineKind, palette: HighlightPalette) -> Color {
        switch kind {
        case .addition: Color(syntax: palette.additionBackground)
        case .deletion: Color(syntax: palette.deletionBackground)
        case .context: Color(syntax: palette.background)
        }
    }

    static func marker(_ kind: PatchLineKind) -> Color {
        switch kind {
        case .addition: .green
        case .deletion: .red
        case .context: .secondary
        }
    }
}
