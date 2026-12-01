import LinUICore
import SwiftUI

/// A GitHub pull request linked to the issue. Clicking opens it on GitHub.
struct PullRequestCard: View {
    var pullRequest: LinkedPullRequest

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            openURL(pullRequest.url)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: pullRequest.status.symbolName)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 4) {
                    Text(pullRequest.title)
                        .font(.callout.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    Text(pullRequest.reference)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    if let branch = pullRequest.branch {
                        Text(branchLine(branch))
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    HStack(spacing: 6) {
                        ChipView(title: pullRequest.status.label, tint: tint)
                        if let decision = pullRequest.reviewDecisionLabel {
                            ChipView(title: decision, tint: .secondary)
                        }
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(
                    LinUITheme.hairline,
                    lineWidth: 1
                )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Open \(pullRequest.reference) on GitHub")
        .accessibilityLabel(
            "Pull request \(pullRequest.reference), \(pullRequest.title), \(pullRequest.status.label)"
        )
    }

    private var tint: Color {
        pullRequest.status.tint
    }

    private func branchLine(_ branch: String) -> String {
        guard let target = pullRequest.targetBranch else {
            return branch
        }
        return "\(branch) → \(target)"
    }
}

extension LinkedPullRequest.Status {
    /// The card's and the Review tab switcher's icon.
    var symbolName: String {
        switch self {
        case .merged:
            "arrow.triangle.merge"
        case .closed:
            "xmark.circle"
        case .draft:
            "pencil.circle"
        case .open, .unknown:
            "arrow.triangle.pull"
        }
    }

    var tint: Color {
        switch self {
        case .open:
            Color(red: 0.30, green: 0.72, blue: 0.45)
        case .merged:
            Color(red: 0.60, green: 0.45, blue: 0.90)
        case .closed:
            Color(red: 0.90, green: 0.35, blue: 0.35)
        case .draft, .unknown:
            .secondary
        }
    }
}
