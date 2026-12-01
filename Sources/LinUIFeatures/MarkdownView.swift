import LinUICore
import SwiftUI

/// Renders a parsed Markdown message in full. Nothing is truncated: paragraphs
/// wrap, and wide code blocks scroll sideways.
struct MarkdownView: View {
    var document: MarkdownDocument
    var font: Font = .body

    var body: some View {
        MarkdownBlocksView(blocks: document.blocks, font: font)
            .textSelection(.enabled)
            .tint(LinUITheme.link)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MarkdownBlocksView: View {
    var blocks: [MarkdownBlock]
    var font: Font

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block, font: font)
            }
        }
    }
}

struct MarkdownBlockView: View {
    var block: MarkdownBlock
    var font: Font

    var body: some View {
        switch block {
        case let .paragraph(runs):
            inline(runs, font: font)
        case let .heading(level, runs):
            inline(runs, font: headingFont(level))
                .padding(.top, 2)
        case let .list(list):
            MarkdownListView(list: list, font: font)
        case let .code(_, text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: text)
                    .font(.system(.callout, design: .monospaced))
                    .fixedSize()
                    .padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(LinUITheme.codeBackground)
            )
        case let .quote(blocks):
            MarkdownBlocksView(blocks: blocks, font: font)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(LinUITheme.quoteBar)
                        .frame(width: 3)
                }
        case .rule:
            Divider()
                .overlay(LinUITheme.hairline)
        }
    }

    private func inline(_ runs: [MarkdownRun], font: Font) -> some View {
        Text(MarkdownText.attributed(runs, font: font))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title2.weight(.semibold)
        case 2: .title3.weight(.semibold)
        default: .headline
        }
    }
}

struct MarkdownListView: View {
    var list: MarkdownList
    var font: Font

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    marker(index: index, item: item)
                        .font(font)
                    MarkdownBlocksView(blocks: item.blocks, font: font)
                }
            }
        }
        .padding(.leading, 4)
    }

    @ViewBuilder
    private func marker(index: Int, item: MarkdownListItem) -> some View {
        if let checked = item.checked {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(checked ? LinUITheme.accent : Color.secondary)
                .accessibilityLabel(checked ? "Done" : "Not done")
        } else if list.ordered {
            Text(verbatim: "\(list.start + index).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else {
            Text(verbatim: "•")
                .foregroundStyle(.secondary)
        }
    }
}

/// Turns parsed inline runs into a styled `AttributedString` for `Text`.
enum MarkdownText {
    static func attributed(_ runs: [MarkdownRun], font: Font) -> AttributedString {
        var result = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            let runFont: Font = self.font(for: run.styles, base: font)
            piece.font = runFont
            if run.styles.contains(.code) {
                let background: Color = LinUITheme.codeBackground
                piece.backgroundColor = background
            }
            if run.styles.contains(.strikethrough) {
                piece.strikethroughStyle = Text.LineStyle.single
            }
            if run.isMention {
                let foreground: Color = LinUITheme.mention
                let background: Color = LinUITheme.mentionBackground
                piece.foregroundColor = foreground
                piece.backgroundColor = background
            } else if run.link != nil {
                let foreground: Color = LinUITheme.link
                piece.foregroundColor = foreground
            }
            if let link = run.link {
                piece.link = link
            }
            result.append(piece)
        }
        return result
    }

    private static func font(for styles: MarkdownStyle, base: Font) -> Font {
        var font = styles.contains(.code) ? base.monospaced() : base
        if styles.contains(.strong) {
            font = font.bold()
        }
        if styles.contains(.emphasis) {
            font = font.italic()
        }
        return font
    }
}
