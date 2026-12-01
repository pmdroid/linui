import LinUICore
import SwiftUI

/// One thread in the issue's activity: the top-level comment, its replies,
/// and a reply box at the end.
///
/// The thread the notification is about always shows its box. Other threads
/// show a Reply button, and keep the box open while it holds a draft or an
/// error.
struct CommentThreadView: View {
    var thread: CommentThread
    var issueID: String
    var notifiedCommentID: String?
    var isNotifiedThread: Bool
    var composer: ReplyComposer
    /// The Reply button was clicked for this thread.
    var isOpen: Bool
    var open: @MainActor () -> Void

    private var target: ReplyTarget {
        ReplyTarget(issueID: issueID, parentID: thread.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(thread.comments) { comment in
                CommentRow(
                    comment: comment,
                    isReply: comment.id != thread.id,
                    isNotified: comment.id == notifiedCommentID,
                    isPending: composer.isPending(commentID: comment.id)
                )
            }
            Group {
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
            .padding(.leading, 30)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isNotifiedThread ? LinUITheme.card : Color.clear)
        )
    }

    private var showsReplyBox: Bool {
        isNotifiedThread
            || isOpen
            || !composer.draft(for: target).isEmpty
            || composer.error(for: target) != nil
    }
}

struct CommentRow: View {
    var comment: IssueComment
    var isReply: Bool
    var isNotified: Bool
    var isPending: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            AvatarView(person: comment.author, size: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(comment.author.displayName)
                        .font(.subheadline.weight(.semibold))
                    Text(isPending ? "Sending…" : RelativeTime.string(
                        from: comment.createdAt,
                        style: .sentence
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Text(Self.markdown(comment.body))
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, isReply ? 30 : 0)
        .opacity(isPending ? 0.6 : 1)
        .overlay(alignment: .leading) {
            if isNotified {
                Rectangle()
                    .fill(LinUITheme.accent)
                    .frame(width: 2)
                    .offset(x: -10)
            }
        }
    }

    /// Inline Markdown (bold, code, links) with line breaks kept. Falls back
    /// to the raw text when it does not parse.
    private static func markdown(_ body: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: body, options: options)) ?? AttributedString(body)
    }
}
