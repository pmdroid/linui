import LinUICore
import SwiftUI

/// The detail header: who did what and when, then the full message.
///
/// Shows the reaction emoji, the context (the comment a reply answers, or the
/// project update a comment is on), and the comment or update body as Markdown,
/// without truncation.
struct NotificationMessageView: View {
    var item: InboxItem
    var replies: ReplyComposer

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let emoji = item.message.reactionEmoji {
                Text(verbatim: emoji)
                    .font(.system(size: 30))
                    .accessibilityLabel("Reaction \(emoji)")
            }
            content
            if let target = item.replyTarget {
                ReplyBox(
                    composer: replies,
                    target: target,
                    placeholder: "Reply to \(item.actor.displayName)…"
                )
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LinUITheme.card))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            AvatarView(person: item.actor, size: 24)
                .overlay(alignment: .bottomTrailing) {
                    NotificationKindIcon(kind: item.kind, size: 13)
                        .offset(x: 4, y: 4)
                }
            headline
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(RelativeTime.string(from: item.createdAt, style: .sentence))
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(Text(item.createdAt, format: .dateTime.weekday().month().day().hour().minute()))
            if let url = item.url {
                Button {
                    openURL(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Open in Linear (Return)")
                .accessibilityLabel("Open in Linear")
            }
        }
    }

    /// "Maya Chen mentioned you" as one wrapping line, the name in bold.
    private var headline: Text {
        let name = Text(item.eventActorName).fontWeight(.semibold)
        let label = Text(item.eventLabel).foregroundStyle(.secondary)
        return Text("\(name) \(label)")
    }

    @ViewBuilder
    private var content: some View {
        let message = item.message
        if let parent = item.quotedParentComment {
            quoted(parent, title: "In reply to \(parent.author?.displayName ?? "a comment")")
        }
        if let update = message.projectUpdate, message.comment != nil {
            quoted(update, title: "Project update" + (update.author.map { " by \($0.displayName)" } ?? ""))
        }
        if let comment = item.visibleComment {
            if item.kind == .reaction {
                quoted(comment, title: comment.author?.displayName ?? "Comment")
            } else {
                MarkdownView(document: comment.document)
            }
        } else if let update = message.projectUpdate {
            VStack(alignment: .leading, spacing: 8) {
                Label("Project update", systemImage: NotificationKind.projectUpdate.symbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                MarkdownView(document: update.document)
            }
        }
    }

    private func quoted(_ message: MessageBody, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let author = message.author {
                    AvatarView(person: author, size: 16)
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            MarkdownView(document: message.document, font: .callout)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(LinUITheme.quoteBar)
                .frame(width: 3)
        }
    }
}
