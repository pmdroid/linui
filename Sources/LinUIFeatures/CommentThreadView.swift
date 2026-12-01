import LinUICore
import SwiftUI

/// One thread in the issue's activity: the top-level comment, its replies,
/// and a reply box at the end.
///
/// The thread the notification is about always shows its box. Other threads
/// show a Reply button, and keep the box open while it holds a draft or an
/// error. Resolved threads start collapsed unless they hold the notified
/// comment. Every row carries its comment ID so a `ScrollViewReader` can
/// scroll to it.
struct CommentThreadView: View {
    var thread: CommentThread
    var issueID: String
    var notifiedCommentID: String?
    var isNotifiedThread: Bool
    var composer: ReplyComposer
    /// The Reply button was clicked for this thread.
    var isOpen: Bool
    var open: @MainActor () -> Void

    @State private var isExpanded: Bool

    init(
        thread: CommentThread,
        issueID: String,
        notifiedCommentID: String?,
        isNotifiedThread: Bool,
        composer: ReplyComposer,
        isOpen: Bool,
        open: @escaping @MainActor () -> Void
    ) {
        self.thread = thread
        self.issueID = issueID
        self.notifiedCommentID = notifiedCommentID
        self.isNotifiedThread = isNotifiedThread
        self.composer = composer
        self.isOpen = isOpen
        self.open = open
        _isExpanded = State(initialValue: !thread.isResolved || isNotifiedThread)
    }

    private var target: ReplyTarget {
        ReplyTarget(issueID: issueID, parentID: thread.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if thread.isResolved {
                resolvedHeader
            }
            if isExpanded {
                ForEach(thread.comments) { comment in
                    CommentRow(
                        comment: comment,
                        isReply: comment.id != thread.id,
                        isNotified: comment.id == notifiedCommentID,
                        isPending: composer.isPending(commentID: comment.id)
                    )
                    .id(comment.id)
                }
                replyControl
                    .padding(.leading, 30)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isNotifiedThread ? LinUITheme.card : Color.clear)
        )
        .onChange(of: isNotifiedThread) { _, notified in
            if notified {
                isExpanded = true
            }
        }
    }

    @ViewBuilder
    private var replyControl: some View {
        if showsReplyBox {
            ReplyBox(
                composer: composer,
                target: target,
                placeholder: "Reply in thread…",
                autofocus: isOpen && !isNotifiedThread
            )
        } else {
            Button("Reply", action: open)
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
        }
    }

    private var showsReplyBox: Bool {
        isNotifiedThread
            || isOpen
            || !composer.draft(for: target).isEmpty
            || composer.error(for: target) != nil
    }

    private var resolvedHeader: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color(red: 0.30, green: 0.72, blue: 0.45))
                Text(resolvedText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded ? "Collapse resolved thread" : "Expand resolved thread")
    }

    private var resolvedText: String {
        let count = thread.comments.count
        let noun = count == 1 ? "comment" : "comments"
        if let name = thread.root?.resolvedBy?.displayName {
            return "Resolved by \(name) · \(count) \(noun)"
        }
        return "Resolved · \(count) \(noun)"
    }
}

struct CommentRow: View {
    var comment: IssueComment
    var isReply: Bool
    var isNotified: Bool
    var isPending: Bool

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            AvatarView(person: comment.author, size: 22)
            VStack(alignment: .leading, spacing: 4) {
                header
                MarkdownView(document: MarkdownDocument(parsing: comment.body), font: .callout)
            }
        }
        .padding(isNotified ? 8 : 0)
        .background {
            if isNotified {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinUITheme.accent.opacity(0.18))
            }
        }
        .overlay {
            if isNotified {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(LinUITheme.accent.opacity(0.75), lineWidth: 1)
            }
        }
        .padding(.leading, isReply ? 30 : 0)
        .opacity(isPending ? 0.6 : 1)
        .contextMenu {
            if let url = comment.url {
                Button("Open Comment in Linear") {
                    openURL(url)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(comment.author.displayName)
                .font(.subheadline.weight(.semibold))
            Text(isPending ? "Sending…" : RelativeTime.string(from: comment.createdAt, style: .sentence))
                .font(.caption)
                .foregroundStyle(.secondary)
            if comment.editedAt != nil, !isPending {
                Text("edited")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            if isNotified {
                ChipView(title: "From this notification", tint: LinUITheme.accent)
            }
        }
    }
}
