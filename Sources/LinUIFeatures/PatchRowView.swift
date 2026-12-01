import GitHubAPI
import LinUICore
import SwiftUI

/// One row of a file diff: a hunk header, a unified line, a split pair, or a
/// review thread under its line.
///
/// Source lines take their syntax colors from `highlighted`, keyed by
/// `PatchLine.id`. Until the file's highlighting pass finishes the map is
/// empty and the row shows plain text in the palette's text color, so
/// scrolling never waits on the lexer. Equatable, so a row is only redrawn
/// when its line, its colors or the appearance change.
struct PatchRowView: View, Equatable {
    var row: PatchRow
    var palette: HighlightPalette
    var highlighted: [PatchLine.ID: HighlightedLine] = [:]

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
                LineNumber(value: line.oldLine)
                LineNumber(value: line.newLine)
                PatchLineText(line: line, highlighted: highlighted[line.id], palette: palette)
            }
            .background(PatchColors.background(line.kind, palette: palette))
        case let .pair(left, right):
            HStack(alignment: .top, spacing: 0) {
                half(left, number: left?.oldLine)
                Rectangle().fill(LinUITheme.hairline).frame(width: 1)
                half(right, number: right?.newLine)
            }
        case let .thread(thread):
            ReviewThreadCard(thread: thread, caption: nil)
        }
    }

    private func half(_ line: PatchLine?, number: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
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
