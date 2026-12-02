import GitHubAPI
import SwiftUI

/// The bar under the diff: the review summary, the pending count, and
/// Comment / Request changes / Approve.
///
/// A failed submit shows why, under the summary, and keeps every draft that
/// wasn't sent. Comments whose line left the diff are listed here, since they
/// have no line to sit under.
struct ReviewSubmitBar: View {
    var diff: PullRequestDiff
    var composer: PullRequestReviewComposer
    /// The connected GitHub login. GitHub doesn't let authors approve or
    /// request changes on their own pull request.
    var viewerLogin: String?
    var isSample: Bool
    var suggestedEvent: ReviewEvent?
    /// Runs after a successful submit, to reload the pull request.
    var onSubmitted: () async -> Void

    @State private var confirmsDiscard = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReviewSubmitStatus(composer: composer, openURL: { openURL($0) })
            UnplacedDrafts(diff: diff, composer: composer)
            SummaryField(composer: composer)
            HStack(spacing: 10) {
                Label(pendingText, systemImage: "text.bubble")
                Text(isSample ? "Sample workspace · nothing is sent" : "Submits to GitHub · syncs to Linear")
                Spacer(minLength: 8)
                if composer.isSubmitting {
                    ProgressView()
                        .controlSize(.small)
                }
                if !composer.draft.isEmpty {
                    Button("Discard…", role: .destructive) {
                        confirmsDiscard = true
                    }
                    .disabled(composer.isSubmitting)
                    .help("Discard the summary and every pending comment")
                }
                buttons
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(LinUITheme.window)
        .confirmationDialog("Discard this review?", isPresented: $confirmsDiscard) {
            Button("Discard Drafts", role: .destructive) {
                composer.discardAll()
            }
        } message: {
            Text("The summary and every pending comment and reply are deleted. Nothing is sent to GitHub.")
        }
    }

    /// Approve is the prominent button, unless an applied review suggestion
    /// highlighted another (`composer.preferredEvent`). The highlight only
    /// marks the suggested button: each one still submits as itself.
    private var buttons: some View {
        HStack(spacing: 6) {
            ForEach([ReviewEvent.comment, .requestChanges, .approve], id: \.self) { (event: ReviewEvent) in
                if event == highlighted {
                    submitButton(event)
                        .buttonStyle(.borderedProminent)
                        .tint(Self.tint(event))
                } else {
                    submitButton(event)
                }
            }
        }
        .font(.callout)
    }

    private var highlighted: ReviewEvent {
        .approve
    }

    static func tint(_ event: ReviewEvent) -> Color {
        switch event {
        case .approve: .green
        case .comment: LinUITheme.accentFill
        case .requestChanges: .orange
        }
    }

    private func submitButton(_ event: ReviewEvent) -> some View {
        Button {
            Task {
                if await composer.submit(event, against: diff) {
                    await onSubmitted()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(event.label)
                if event == suggestedEvent {
                    Text("✦ suggested").font(.caption2)
                }
            }
        }
        .modifier(ReviewSubmitShortcut(event: event))
        .disabled(composer.isSubmitting || (isOwnPullRequest && event != .comment))
        .help(help(event))
    }

    private var isOwnPullRequest: Bool {
        viewerLogin.map { $0.caseInsensitiveCompare(diff.metadata.author.login) == .orderedSame } ?? false
    }

    private func help(_ event: ReviewEvent) -> String {
        if isOwnPullRequest, event != .comment {
            return "GitHub doesn't let you \(event == .approve ? "approve" : "request changes on") "
                + "your own pull request"
        }
        switch event {
        case .comment:
            return "Submit general feedback without approving"
        case .requestChanges:
            return "Submit feedback that must be addressed before merging"
        case .approve:
            return "Submit feedback and approve merging these changes"
        }
    }

    private var pendingText: String {
        let comments = composer.draft.comments.count
        let replies = composer.draft.replies.count
        if comments + replies == 0 {
            return "No pending comments"
        }
        var parts: [String] = []
        if comments > 0 {
            parts.append(comments == 1 ? "1 comment" : "\(comments) comments")
        }
        if replies > 0 {
            parts.append(replies == 1 ? "1 reply" : "\(replies) replies")
        }
        return parts.joined(separator: ", ") + " pending"
    }
}

private struct ReviewSubmitShortcut: ViewModifier {
    var event: ReviewEvent

    func body(content: Content) -> some View {
        if event == .comment {
            content.keyboardShortcut(.return, modifiers: .command)
        } else {
            content
        }
    }
}

private struct SummaryField: View {
    @Bindable var composer: PullRequestReviewComposer

    var body: some View {
        TextField("Leave a review summary (Markdown)", text: $composer.summary, axis: .vertical)
            .lineLimit(1 ... 6)
            .textFieldStyle(.roundedBorder)
            .disabled(composer.isSubmitting)
    }
}

/// The outcome of the last submit: why it failed, or that it went through.
private struct ReviewSubmitStatus: View {
    var composer: PullRequestReviewComposer
    var openURL: (URL) -> Void

    var body: some View {
        switch composer.phase {
        case .idle, .submitting:
            EmptyView()
        case let .submitted(event):
            HStack(spacing: 8) {
                Label("\(event.doneLabel) on GitHub", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Spacer()
                Button("Dismiss") {
                    composer.dismissStatus()
                }
                .buttonStyle(.borderless)
            }
            .font(.callout)
        case let .failed(error):
            failure(error)
        }
    }

    private func failure(_ error: ReviewSubmitError) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(error.title, systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            Text(error.message)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text("Your drafts are kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if case let .ssoRequired(url) = error, let url {
                    Button("Authorize on GitHub") {
                        openURL(url)
                    }
                }
                Button("Dismiss") {
                    composer.dismissStatus()
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

/// Pending comments with no line to sit under, and replies to threads the
/// diff doesn't show, so they can be copied or discarded.
private struct UnplacedDrafts: View {
    var diff: PullRequestDiff
    var composer: PullRequestReviewComposer
    @State private var isExpanded = true

    var body: some View {
        let comments = diff.unplacedComments(composer.draft.comments)
        let replies = composer.orphanedReplies(in: diff)
        if !comments.isEmpty || !replies.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(comments) { draft in
                            PendingDraftView(
                                caption: "\(draft.path) · \(draft.anchor.caption)",
                                text: draft.body,
                                onUpdate: { composer.updateComment(draft.id, body: $0) },
                                onDelete: { composer.discardComment(draft.id) }
                            )
                        }
                        ForEach(replies) { reply in
                            PendingDraftView(
                                caption: "Reply on \(reply.path)",
                                text: reply.body,
                                onUpdate: { composer.updateReply(reply.id, body: $0) },
                                onDelete: { composer.discardReply(reply.id) }
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 160)
            } label: {
                Text(label(comments: comments.count, replies: replies.count))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
        }
    }

    private func label(comments: Int, replies: Int) -> String {
        var parts: [String] = []
        if comments > 0 {
            parts.append(comments == 1
                ? "1 pending comment is on a line that isn't in this diff"
                : "\(comments) pending comments are on lines that aren't in this diff")
        }
        if replies > 0 {
            parts.append(replies == 1
                ? "1 pending reply is on a thread that isn't shown"
                : "\(replies) pending replies are on threads that aren't shown")
        }
        return parts.joined(separator: ". ")
    }
}
