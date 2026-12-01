import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// A Guide section's kind as a small caps label: CORE, SUPPORTING, TESTS,
/// CONFIG, GENERATED. Nil is the Diff tab's group of files the Guide doesn't
/// cover.
struct GuideKindLabel: View {
    var kind: GuideSectionKind?

    var body: some View {
        Text(Self.label(kind).uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Self.color(kind))
            .lineLimit(1)
            .fixedSize()
    }

    static func label(_ kind: GuideSectionKind?) -> String {
        switch kind {
        case .core: "Core"
        case .supporting: "Supporting"
        case .tests: "Tests"
        case .config: "Config"
        case .generated: "Generated"
        case nil: "Not in the guide"
        }
    }

    static func color(_ kind: GuideSectionKind?) -> Color {
        switch kind {
        case .core: LinUITheme.accent
        case .supporting, .tests, .config: LinUITheme.secondaryText
        case .generated, nil: Color.secondary
        }
    }
}

/// A section's header: the disclosure chevron, the kind, title and size,
/// and the explanation while it is open. The chevron opens and collapses
/// it; the rest scrolls to its hunks and highlights them.
struct GuideSectionHeader: View {
    var section: GuideOutline.Section
    var isExpanded: Bool
    var isFocused: Bool
    var toggle: () -> Void
    var select: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: toggle) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.borderless)
            .padding(.top, 1)
            .help(isExpanded ? "Collapse this group" : "Expand this group")
            .accessibilityLabel(isExpanded ? "Collapse \(section.title)" : "Expand \(section.title)")
            Button(action: select) {
                summary
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show this group's hunks and highlight them")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isFocused ? LinUITheme.accent : LinUITheme.hairline, lineWidth: isFocused ? 1.5 : 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                GuideKindLabel(kind: section.kind)
                Spacer(minLength: 8)
                Text(section.files.count == 1 ? "1 file" : "\(section.files.count) files")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                DiffStat(additions: section.additions, deletions: section.deletions)
            }
            Text(section.title)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if isExpanded {
                Text(section.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A file in an open section: its path, size, comment count and Show in
/// Diff. Files without a text diff say why under the path.
struct GuideFileHeader: View {
    var file: GuideOutline.File
    var showInDiff: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: FileStatusStyle.symbol(file.diff.file.status))
                    .foregroundStyle(FileStatusStyle.color(file.diff.file.status))
                    .help(file.diff.file.status.capitalized)
                Text(file.path)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .textSelection(.enabled)
                DiffStat(additions: file.diff.file.additions, deletions: file.diff.file.deletions)
                Spacer(minLength: 8)
                if file.diff.threadCount > 0 {
                    Label("\(file.diff.threadCount)", systemImage: "text.bubble")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Button(action: showInDiff) {
                    Label("Show in Diff", systemImage: "arrow.right.doc.on.clipboard")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Show this file in the Diff tab")
            }
            if let notice = file.diff.content.notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 6)
    }
}

/// One hunk inline: its header, which jumps to it and highlights it, and
/// its rows with review threads, drafts and the comment button.
struct GuideHunkView: View {
    var hunk: GuideHunkRef
    /// The hunk's rows from the file's rows, header first.
    var rows: ArraySlice<PatchRow>
    var path: String
    var source: PatchHighlightSource
    var colors: HighlightedDiff?
    var palette: HighlightPalette
    var isHighlighted: Bool
    var select: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: select) {
                HStack(spacing: 6) {
                    Text(hunk.header)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color(syntax: palette.hunkHeader))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(syntax: palette.hunkHeaderBackground))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Jump to this hunk and highlight it")
            .accessibilityLabel("Hunk \(hunk.header) in \(path)")
            ForEach(Array(rows.dropFirst())) { (row: PatchRow) in
                PatchRowView(
                    row: row,
                    path: path,
                    palette: palette,
                    highlighted: source.highlighted(row, in: colors)
                )
                .equatable()
            }
        }
        .background(Color(syntax: palette.background))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(
                    isHighlighted ? LinUITheme.accent : LinUITheme.hairline,
                    lineWidth: isHighlighted ? 2 : 1
                )
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}

/// A risk note: what to watch, and links to the hunks it points at.
struct GuideRiskNote: View {
    var risk: GuideRisk
    var outline: GuideOutline
    var jump: (GuideFocus) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("WATCH")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(LinUITheme.warning)
            Text(risk.note)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            ForEach(Array(risk.refs.enumerated()), id: \.offset) { _, ref in
                if let target = target(ref) {
                    Button(refTitle(ref)) {
                        jump(target)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.monospaced())
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinUITheme.warning.opacity(0.1))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(LinUITheme.warning.opacity(0.45), lineWidth: 1)
        }
    }

    /// The hunk the ref names, or the file's first shown hunk, or the
    /// file's section.
    private func target(_ ref: GuideRiskRef) -> GuideFocus? {
        guard let section = outline.section(containing: ref.path),
              let file = section.files.first(where: { $0.path == ref.path })
        else {
            return nil
        }
        if let hunk = ref.hunk, file.hunks.contains(where: { $0.id == hunk.id }) {
            return .hunk(GuideHunkAnchor(path: ref.path, hunk: hunk.id))
        }
        if let first = file.anchors.first {
            return .hunk(first)
        }
        return .section(section.id)
    }

    private func refTitle(_ ref: GuideRiskRef) -> String {
        let name = ref.path.split(separator: "/").last.map(String.init) ?? ref.path
        guard let hunk = ref.hunk else {
            return name
        }
        return "\(name) · line \(hunk.newLines.start)"
    }
}
