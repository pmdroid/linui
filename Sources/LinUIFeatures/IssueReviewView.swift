import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// The issue's Review tab: one linked pull request's Guide and diff, review
/// threads, drafts and submit bar, inline in the detail column. Several
/// linked pull requests get a switcher above the diff.
///
/// Without a GitHub account the pane shows the connect prompt in place of
/// the diff. The sample workspace loads `SamplePullRequest`.
struct IssueReviewView: View {
    /// Height left over for the tab bar when the pane fills the column.
    static let tabBarAllowance: CGFloat = 64
    static let minimumPaneHeight: CGFloat = 380

    var detail: IssueDetail
    var initialPullRequestID: String?

    @Environment(\.reviewsUseSampleData) private var usesSampleData
    /// The pull request picked in the switcher. Nil opens the default one.
    @State private var pickedID: String?

    var body: some View {
        let choices = LinkedReviewChoices(detail.linkedPullRequests)
        let selected = choices.selected(pickedID ?? initialPullRequestID)
        VStack(alignment: .leading, spacing: 10) {
            if choices.hasSeveral {
                switcher(choices, selectedID: selected?.id)
            }
            if let selected {
                if let ref = selected.ref {
                    pane(for: ref)
                } else {
                    unloadable(selected.pullRequest)
                }
            }
        }
    }

    /// The pane is as tall as the detail column, less the tab bar, so the
    /// diff scrolls inside it while the tab bar stays reachable.
    private func pane(for ref: PullRequestRef) -> some View {
        InlinePullRequestReview(
            request: PullRequestWindowRequest(
                ref: ref,
                issueURL: detail.url,
                issueIdentifier: detail.identifier,
                usesSampleData: usesSampleData
            ),
            linkedIssue: GuideLinkedIssue(detail)
        )
        .containerRelativeFrame(.vertical) { length, _ in
            max(length - Self.tabBarAllowance, Self.minimumPaneHeight)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(LinUITheme.hairline, lineWidth: 1)
        }
    }

    private func switcher(_ choices: LinkedReviewChoices, selectedID: String?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(choices.choices) { choice in
                    switcherButton(choice, isSelected: choice.id == selectedID)
                }
            }
        }
    }

    private func switcherButton(_ choice: LinkedReviewChoices.Choice, isSelected: Bool) -> some View {
        let pullRequest = choice.pullRequest
        return Button {
            pickedID = choice.id
        } label: {
            HStack(spacing: 6) {
                Image(systemName: pullRequest.status.symbolName)
                    .foregroundStyle(pullRequest.status.tint)
                Text("#\(pullRequest.number)")
                    .font(.caption.monospaced().weight(.semibold))
                Text(pullRequest.title)
                    .font(.caption)
                    .lineLimit(1)
                    .frame(maxWidth: 220, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(isSelected ? LinUITheme.selectedFill : LinUITheme.card))
            .overlay {
                Capsule().stroke(
                    isSelected ? LinUITheme.accent.opacity(0.6) : LinUITheme.hairline,
                    lineWidth: 1
                )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(pullRequest.reference) · \(pullRequest.status.label)")
        .accessibilityLabel("Pull request \(pullRequest.reference), \(pullRequest.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A linked pull request without a GitHub repository LinUI can read.
    private func unloadable(_ pullRequest: LinkedPullRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PullRequestCard(pullRequest: pullRequest)
            Label(
                "LinUI can't tell which GitHub repository this pull request is in. Open it to review it on GitHub.",
                systemImage: "info.circle"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
