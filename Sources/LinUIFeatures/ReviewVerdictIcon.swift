import LinUIAgent
import LinUICore
import SwiftUI

extension ReviewVerdict {
    /// Green for Approve, blue for Comment, orange for Request changes.
    var tint: Color {
        switch self {
        case .approve: LinUITheme.tint(.green)
        case .comment: LinUITheme.tint(.blue)
        case .requestChanges: LinUITheme.tint(.orange)
        }
    }
}

/// The small tinted verdict symbol on an inbox or menu bar row whose pull
/// request has a cached review suggestion for its current head. The tooltip
/// is the suggestion's one-line rationale.
struct ReviewVerdictIcon: View {
    var badge: ReviewSuggestionBadge
    var size: CGFloat = 12

    var body: some View {
        Image(systemName: badge.symbolName)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(badge.verdict.tint)
            .help(badge.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(badge.accessibilityLabel)
    }
}
