import SwiftUI

/// Under a pull request row: one line from the pull request's Guide (the
/// first sentence of its overview). Only the line; the Guide's sections stay
/// in the Review tab.
struct GuideSummaryLine: View {
    var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "list.bullet.rectangle")
                .font(.caption2)
                .foregroundStyle(LinUITheme.accent)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .help("Guide: \(text)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Guide: \(text)")
    }
}
