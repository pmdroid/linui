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
                Text(title.uppercased())
                    .foregroundStyle(tint)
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
        .accessibilityLabel(title)
        .accessibilityValue(
            "\(count) comments, \(isExpanded ? "expanded" : "collapsed")"
        )
        .accessibilityAddTraits(.isHeader)
    }

    private var title: String {
        switch severity {
        case .blocking: "Blocking"
        case .shouldFix: "Should fix"
        case .question: "Questions"
        case .nit: "Nit / optional"
        case .other: "Other"
        }
    }

    private var tint: Color {
        switch severity {
        case .blocking: LinUITheme.tint(.red)
        case .shouldFix: LinUITheme.warning
        case .question: LinUITheme.accent
        case .nit, .other: .secondary
        }
    }
}
