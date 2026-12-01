import GitHubAPI
import LinUICore
import SwiftUI

/// The review pane a Reviews row opens: the pull request, its linked Linear
/// issues, and below them the same inline diff and review as an issue's
/// Review tab.
struct ReviewPaneView: View {
    var row: ReviewRow?

    @Environment(\.reviewsUseSampleData) private var usesSampleData

    var body: some View {
        Group {
            if let row {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 14) {
                        header(row.pullRequest)
                        if !row.linkedIssues.isEmpty {
                            linkedIssues(row.linkedIssues)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    // The connect prompt shows here when GitHub isn't connected.
                    InlinePullRequestReview(request: request(for: row))
                }
            } else {
                ContentUnavailableView(
                    "No pull request selected",
                    systemImage: "arrow.triangle.pull",
                    description: Text("Choose a pull request to review it.")
                )
            }
        }
        .background(LinUITheme.detail)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ pullRequest: ReviewPullRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(pullRequest.key.description)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Link("Open on GitHub", destination: pullRequest.key.url)
                    .font(.caption)
            }
            Text(pullRequest.title)
                .font(.title3.weight(.semibold))
                .textSelection(.enabled)
            HStack(spacing: 8) {
                AvatarView(person: pullRequest.author, size: 22)
                Text(pullRequest.author.displayName)
                    .font(.subheadline.weight(.semibold))
                Text("updated \(RelativeTime.string(from: pullRequest.updatedAt, style: .sentence))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if pullRequest.isDraft {
                    chip("Draft", tint: .secondary)
                }
                ForEach(pullRequest.labels) { label in
                    chip(label.name, tint: Color(hex: label.color) ?? LinUITheme.accent)
                }
            }
        }
    }

    private func linkedIssues(_ issues: [LinkedIssue]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(issues.count == 1 ? "Linked issue" : "Linked issues")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(issues) { issue in
                HStack(spacing: 8) {
                    Text(issue.identifier)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LinUITheme.accent)
                    Text(issue.title)
                        .font(.callout)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let project = issue.projectName {
                        chip(project, tint: LinUITheme.accent)
                    }
                    if let url = issue.url {
                        Link("Open in Linear", destination: url)
                            .font(.caption)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LinUITheme.card))
    }

    private func request(for row: ReviewRow) -> PullRequestWindowRequest {
        PullRequestWindowRequest(
            ref: PullRequestRef(key: row.pullRequest.key),
            issueURL: row.linkedIssues.first?.url,
            issueIdentifier: row.linkedIssues.first?.identifier,
            usesSampleData: usesSampleData
        )
    }

    private func chip(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.22)))
            .foregroundStyle(tint)
    }
}
