import GitHubAPI
import SwiftUI

/// One row of a file diff: a hunk header, a unified line, a split pair, or a
/// review thread under its line.
struct PatchRowView: View {
    var row: PatchRow

    var body: some View {
        switch row.content {
        case let .hunk(header):
            Text(header)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PatchColors.hunk)
        case let .line(line):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                LineNumber(value: line.oldLine)
                LineNumber(value: line.newLine)
                PatchLineText(line: line)
            }
            .background(PatchColors.background(line.kind))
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
                PatchLineText(line: line)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(line.map { PatchColors.background($0.kind) } ?? PatchColors.filler)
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

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(marker)
                .foregroundStyle(PatchColors.marker(line.kind))
                .frame(width: 14, alignment: .leading)
            Text(line.text.isEmpty ? " " : line.text)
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

    private var marker: String {
        switch line.kind {
        case .addition: "+"
        case .deletion: "-"
        case .context: " "
        }
    }
}

enum PatchColors {
    static let hunk = Color(red: 0.36, green: 0.42, blue: 0.82).opacity(0.12)
    static let filler = Color.white.opacity(0.02)

    static func background(_ kind: PatchLineKind) -> Color {
        switch kind {
        case .addition: Color.green.opacity(0.14)
        case .deletion: Color.red.opacity(0.14)
        case .context: Color.clear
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
