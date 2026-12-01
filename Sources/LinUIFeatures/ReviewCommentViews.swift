import GitHubAPI
import LinUICore
import SwiftUI

extension View {
    /// The card review threads and drafts sit in, indented past the line
    /// numbers.
    func reviewCard(pending: Bool = false) -> some View {
        padding(10)
            .frame(maxWidth: 640, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LinUITheme.card))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(pending ? Color.orange.opacity(0.45) : LinUITheme.hairline)
            }
            .padding(.leading, 96)
            .padding(.trailing, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PatchAnchor {
    /// "Line 42", or "Line 41 (base)" for a comment on the old version.
    var caption: String {
        side == .left ? "Line \(line) (base)" : "Line \(line)"
    }
}

enum ReviewMarkdown {
    static func attributed(_ body: String) -> AttributedString {
        let options = AttributedString
            .MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: body, options: options)) ?? AttributedString(body)
    }
}

/// A Markdown text box with Cancel and a save button. ⌘↩ saves, Esc cancels.
struct CommentEditor: View {
    var placeholder: String
    var saveLabel: String
    var onSave: (String) -> Void
    var onCancel: () -> Void

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(
        placeholder: String,
        saveLabel: String,
        initialText: String = "",
        onSave: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.placeholder = placeholder
        self.saveLabel = saveLabel
        self.onSave = onSave
        self.onCancel = onCancel
        _text = State(initialValue: initialText)
    }

    private var isBlank: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $text)
                .font(.callout)
                .focused($isFocused)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 64, maxHeight: 180)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LinUITheme.window))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder)
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .allowsHitTesting(false)
                    }
                }
            HStack(spacing: 8) {
                Text("Markdown. Pending until you submit the review.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(saveLabel) {
                    onSave(text)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(isBlank)
            }
        }
        .onAppear {
            isFocused = true
        }
    }
}

/// A pending comment or reply: a Pending badge, the text, Edit and Delete.
struct PendingDraftView: View {
    var caption: String?
    var text: String
    var onUpdate: (String) -> Void
    var onDelete: () -> Void

    @State private var isEditing = false

    var body: some View {
        if isEditing {
            CommentEditor(
                placeholder: "Leave a comment",
                saveLabel: "Update comment",
                initialText: text,
                onSave: { newText in
                    onUpdate(newText)
                    isEditing = false
                },
                onCancel: { isEditing = false }
            )
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Pending")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.2)))
                        .foregroundStyle(.orange)
                    if let caption {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Edit") {
                        isEditing = true
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    Button("Delete", role: .destructive, action: onDelete)
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                Text(ReviewMarkdown.attributed(text))
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A pending inline comment under its line.
struct DraftCommentRow: View {
    var draft: DraftReviewComment
    @Environment(PullRequestReviewComposer.self) private var composer: PullRequestReviewComposer?

    var body: some View {
        PendingDraftView(
            caption: draft.anchor.caption,
            text: draft.body,
            onUpdate: { composer?.updateComment(draft.id, body: $0) },
            onDelete: { composer?.discardComment(draft.id) }
        )
        .reviewCard(pending: true)
    }
}

/// The editor for a new inline comment, under the line it is for.
struct NewCommentRow: View {
    var path: String
    var anchor: PatchAnchor
    @Environment(PullRequestReviewComposer.self) private var composer: PullRequestReviewComposer?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Comment on \(anchor.caption.lowercased())")
                .font(.caption)
                .foregroundStyle(.secondary)
            CommentEditor(
                placeholder: "Leave a comment",
                saveLabel: "Add review comment",
                onSave: { text in
                    _ = composer?.addComment(text, path: path, anchor: anchor)
                },
                onCancel: { composer?.cancelEditing() }
            )
        }
        .reviewCard(pending: true)
    }
}

/// One review thread: the first comment and its replies, plus pending
/// replies and a Reply button when a review composer is in the environment.
struct ReviewThreadCard: View {
    var thread: ReviewThread
    var caption: String?
    @Environment(PullRequestReviewComposer.self) private var composer: PullRequestReviewComposer?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(thread.comments) { comment in
                ReviewCommentView(comment: comment)
            }
            if let composer {
                replies(composer)
            }
        }
        .reviewCard()
    }

    @ViewBuilder
    private func replies(_ composer: PullRequestReviewComposer) -> some View {
        ForEach(composer.replies(to: thread.id)) { reply in
            PendingDraftView(
                caption: "Reply",
                text: reply.body,
                onUpdate: { composer.updateReply(reply.id, body: $0) },
                onDelete: { composer.discardReply(reply.id) }
            )
        }
        if composer.editing == .reply(threadID: thread.id) {
            CommentEditor(
                placeholder: "Reply",
                saveLabel: "Add reply",
                onSave: { text in
                    _ = composer.addReply(text, to: thread)
                },
                onCancel: { composer.cancelEditing() }
            )
        } else {
            Button {
                composer.startReply(to: thread.id)
            } label: {
                Label("Reply…", systemImage: "arrowshape.turn.up.left")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .help("Add a pending reply. It is posted when you submit the review.")
        }
    }
}

private struct ReviewCommentView: View {
    var comment: ReviewComment

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            AvatarView(
                person: Person(
                    id: comment.author.login,
                    displayName: comment.author.login,
                    avatarURL: comment.author.avatarURL
                ),
                size: 20
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(comment.author.login)
                        .font(.caption.weight(.semibold))
                    Text(RelativeTime.string(from: comment.createdAt, style: .sentence))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(ReviewMarkdown.attributed(comment.body))
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
