import LinUIAgent
import LinUICore
import SwiftUI

struct SeveritySectionHeader: View {
    var severity: ReviewCommentSeverity
    var count: Int
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(severity.title.uppercased())
                    .foregroundStyle(severity.tint)
                Spacer(minLength: 8)
                Text(count, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption.weight(.semibold))
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(severity.title)
        .accessibilityValue(
            "\(count) comments, \(isExpanded ? "expanded" : "collapsed")"
        )
        .accessibilityAddTraits(.isHeader)
    }
}

extension ReviewCommentSeverity {
    var title: String {
        switch self {
        case .blocking: "Blocking"
        case .shouldFix: "Should fix"
        case .question: "Questions"
        case .nit: "Nit / optional"
        case .other: "Other"
        }
    }

    var tint: Color {
        switch self {
        case .blocking: LinUITheme.tint(.red)
        case .shouldFix: LinUITheme.warning
        case .question: LinUITheme.accent
        case .nit, .other: .secondary
        }
    }
}
