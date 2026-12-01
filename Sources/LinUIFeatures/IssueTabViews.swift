import GitHubAPI
import LinUICore
import SwiftUI

enum IssueDetailTab: String, CaseIterable, Identifiable {
    case overview
    case review
    case activity

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .overview:
            "Overview"
        case .review:
            "Review"
        case .activity:
            "Activity"
        }
    }
}

/// Description, linked pull requests, relations, and other attachments.
struct IssueOverviewView: View {
    var detail: IssueDetail

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if detail.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No description.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            } else {
                MarkdownView(document: MarkdownDocument(parsing: detail.descriptionText))
            }
            if !detail.linkedPullRequests.isEmpty {
                section("Pull requests") {
                    ForEach(detail.linkedPullRequests) { pullRequest in
                        PullRequestCard(pullRequest: pullRequest)
                    }
                }
            }
            if !detail.relations.isEmpty {
                section("Relations") {
                    ForEach(detail.sortedRelations) { relation in
                        relationRow(relation)
                    }
                }
            }
            if !detail.otherAttachments.isEmpty {
                section("Attachments") {
                    ForEach(detail.otherAttachments) { attachment in
                        attachmentRow(attachment)
                    }
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func relationRow(_ relation: IssueRelation) -> some View {
        Button {
            if let url = relation.issue.url {
                openURL(url)
            }
        } label: {
            HStack(spacing: 8) {
                Text(relation.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 92, alignment: .leading)
                StateDot(color: relation.issue.stateColor, type: relation.issue.stateType, size: 9)
                Text(relation.issue.identifier)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(relation.issue.title)
                    .font(.callout)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(relation.issue.url == nil)
        .help("\(relation.issue.identifier) · \(relation.issue.stateName)")
    }

    private func attachmentRow(_ attachment: IssueAttachment) -> some View {
        Button {
            openURL(attachment.url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "paperclip")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(attachment.title)
                        .font(.callout)
                        .lineLimit(1)
                    if let subtitle = attachment.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(attachment.url.absoluteString)
    }
}

/// Linked pull requests, each with Review changes, which opens its diff.
/// Below them, the GitHub connect prompt or the connected account.
struct IssueReviewView: View {
    var detail: IssueDetail

    @Environment(\.reviewsUseSampleData) private var usesSampleData

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(detail.linkedPullRequests) { pullRequest in
                VStack(alignment: .leading, spacing: 6) {
                    PullRequestCard(pullRequest: pullRequest)
                    if let ref = PullRequestRef(linked: pullRequest) {
                        ReviewChangesButton(request: PullRequestWindowRequest(
                            ref: ref,
                            issueURL: detail.url,
                            issueIdentifier: detail.identifier,
                            usesSampleData: usesSampleData
                        ))
                        .controlSize(.small)
                    }
                }
            }
            if !usesSampleData {
                GitHubReviewStatus()
                    .padding(.top, 4)
            }
        }
    }
}
