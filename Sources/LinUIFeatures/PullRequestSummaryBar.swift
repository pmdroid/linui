import GitHubAPI
import LinUICore
import SwiftUI

/// The pull request's header in every review pane: state, title and number,
/// author and CI, then `owner/repo`, the branches, totals, the linked Linear
/// issue and the submitted reviews.
struct PullRequestSummaryBar: View {
    var diff: PullRequestDiff
    var issueIdentifier: String?
    /// Opens the linked issue in Linear from its identifier.
    var issueURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(diff.metadata.state.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(stateColor.opacity(0.25)))
                    .foregroundStyle(stateColor)
                Text(diff.metadata.title)
                    .font(.headline)
                    .lineLimit(1)
                    .textSelection(.enabled)
                Text("#\(diff.metadata.number)")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                author
                if let checks = diff.checks {
                    ChecksBadge(checks: checks)
                }
                Text("\(approvalCount) \(approvalCount == 1 ? "approval" : "approvals")")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            HStack(spacing: 6) {
                Text("\(diff.ref.owner)/\(diff.ref.repo)").monospaced()
                Text("·")
                Text(diff.metadata.headRef).monospaced()
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "arrow.right")
                    .imageScale(.small)
                    .accessibilityLabel("into")
                Text(diff.metadata.baseRef).monospaced()
                Text("·")
                DiffStat(additions: diff.additions, deletions: diff.deletions)
                Text("· \(diff.files.count) files")
                if let count = diff.metadata.commitCount {
                    Text("· \(count) \(count == 1 ? "commit" : "commits")")
                }
                Spacer(minLength: 8)
                if let issueIdentifier {
                    linkedIssue(issueIdentifier)
                }
                Link(destination: diff.metadata.url ?? diff.ref.url) {
                    Label("Open on GitHub", systemImage: "arrow.up.right.square")
                }
                .fixedSize()
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if diff.filesTruncated {
                Label(
                    "GitHub lists at most 3,000 files. Open the pull request on GitHub to see the rest.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var author: some View {
        let login = diff.metadata.author.login
        return HStack(spacing: 6) {
            AvatarView(
                person: Person(id: login, displayName: login, avatarURL: diff.metadata.author.avatarURL),
                size: 18
            )
            Text(login)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .help("Opened by @\(login)")
    }

    @ViewBuilder
    private func linkedIssue(_ identifier: String) -> some View {
        if let issueURL {
            Link(destination: issueURL) {
                Label(identifier, systemImage: "link")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(LinUITheme.accent)
            .help("Open \(identifier) in Linear")
        } else {
            Text(identifier)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LinUITheme.accent)
        }
    }

    private var approvalCount: Int {
        var decisions: [String: PullRequestReview.State] = [:]
        for review in diff.reviews where review.state != .commented && review.state != .pending {
            decisions[review.author.login.lowercased()] = review.state
        }
        return decisions.values.count { $0 == .approved }
    }

    private var stateColor: Color {
        switch diff.metadata.state {
        case .open: .green
        case .draft: .secondary
        case .merged: .purple
        case .closed: .red
        }
    }
}

/// "● Checks 14/14": green when every check passed, orange while some run,
/// red when one failed.
struct ChecksBadge: View {
    var checks: PullRequestChecks

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
            Text(checks.label)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .help(helpText)
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch checks.state {
        case .passing: .green
        case .pending: .orange
        case .failing: .red
        }
    }

    private var helpText: String {
        switch checks.state {
        case .passing: "Every check on the head commit passed"
        case .pending: "\(checks.pending) of \(checks.total) checks are still running"
        case .failing: "\(checks.failed) of \(checks.total) checks failed"
        }
    }
}
