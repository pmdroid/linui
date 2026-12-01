import LinUICore
import SwiftUI

extension Color {
    init(syntax rgb: SyntaxColor) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
    }
}

extension HighlightPalette {
    static func palette(for scheme: ColorScheme) -> HighlightPalette {
        palette(for: scheme == .dark ? HighlightAppearance.dark : .light)
    }

    func attributed(_ line: HighlightedLine) -> AttributedString {
        var result = AttributedString()
        for token in line.tokens {
            var run = AttributedString(token.text)
            run.foregroundColor = Color(syntax: color(for: token.kind))
            result.append(run)
        }
        return result
    }
}

extension HighlightCache {
    /// One cache for the app, so reopening a file at the same revision is instant.
    static let shared = HighlightCache(capacity: 128)
}

extension EnvironmentValues {
    @Entry var highlightCache: HighlightCache = .shared
}

/// A file's diff lines with syntax colors. Rows are lazy, and each row shows
/// plain text until the background highlighting pass for `key` finishes, so
/// scrolling never waits on the lexer.
struct HighlightedDiffView: View {
    var key: HighlightKey
    var lines: [DiffSourceLine]

    @Environment(\.highlightCache) private var cache
    @Environment(\.colorScheme) private var colorScheme
    @State private var highlighted: HighlightedDiff?

    var body: some View {
        let palette = HighlightPalette.palette(for: colorScheme)
        let colored = highlighted.flatMap { $0.lines.count == lines.count ? $0.lines : nil }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                DiffLineRow(
                    kind: lines[index].kind,
                    line: colored?[index] ?? .plain(lines[index].text),
                    palette: palette
                )
                .equatable()
            }
        }
        .task(id: key) {
            highlighted = await cache.highlight(lines, for: key)
        }
    }
}

/// One diff line: a +/- gutter, the colored source, and the row tint.
/// Equatable so rows whose tokens did not change are skipped while scrolling.
struct DiffLineRow: View, Equatable {
    var kind: DiffLineKind
    var line: HighlightedLine
    var palette: HighlightPalette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(marker)
                .foregroundStyle(Color(syntax: palette.color(for: .comment)))
                .frame(width: 18, alignment: .center)
            content
                .textSelection(.enabled)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(syntax: palette.background(for: kind)))
    }

    @ViewBuilder
    private var content: some View {
        if kind == .hunkHeader {
            Text(line.text)
                .foregroundStyle(Color(syntax: palette.hunkHeader))
        } else {
            Text(palette.attributed(line))
        }
    }

    private var marker: String {
        switch kind {
        case .addition: "+"
        case .deletion: "-"
        case .context, .hunkHeader, .note: " "
        }
    }
}

#Preview("Swift diff") {
    let patch = """
    @@ -12,7 +12,9 @@ struct ConflictResolver {
         /// Picks the newer edit.
    -    func resolve(_ local: Item, _ remote: Item) -> Item {
    -        local.updatedAt > remote.updatedAt ? local : remote
    +    @MainActor
    +    func resolve(_ local: Item, _ remote: Item) async throws -> Item {
    +        let merged = try await merger.merge(local, remote, policy: .lastWriteWins)
    +        return merged.with(title: "Resolved", count: 42) // keep both
         }
    """
    return ScrollView {
        HighlightedDiffView(
            key: HighlightKey(revision: "preview", path: "Sources/Sync/ConflictResolver.swift"),
            lines: DiffSourceLine.lines(fromPatch: patch)
        )
    }
    .frame(width: 640, height: 240)
}
