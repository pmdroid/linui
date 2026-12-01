import LinearAPI
import LinUICore
import SwiftUI

public extension ReplyComposer {
    /// Replies posted to the signed-in user's Linear workspace.
    static func linear(
        tokenStore: TokenStore,
        transport: any HTTPTransport = URLSessionTransport()
    ) -> ReplyComposer {
        let authorized = AuthorizedTransport(tokenStore: tokenStore, base: transport)
        return ReplyComposer(creator: LinearCommentClient(transport: authorized))
    }
}

/// Markdown reply field for one thread. ⌘↩ sends while the field has focus.
///
/// The text lives in `ReplyComposer`, keyed by the thread, so it is still
/// there after switching notifications. Two boxes for the same thread show
/// the same draft.
struct ReplyBox: View {
    @Bindable var composer: ReplyComposer
    var target: ReplyTarget
    var placeholder: String
    var autofocus = false

    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            editor
            if let error = composer.error(for: target) {
                errorRow(error)
            }
            footer
        }
        .onAppear {
            if autofocus {
                isFocused = true
            }
        }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $composer[draft: target])
                .font(.callout)
                .scrollContentBackground(.hidden)
                .focused($isFocused)
                .frame(minHeight: 44, idealHeight: 60, maxHeight: 180)
                .accessibilityLabel(placeholder)
            if composer.draft(for: target).isEmpty {
                Text(placeholder)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinUITheme.detail.opacity(0.7))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isFocused ? LinUITheme.accent.opacity(0.8) : LinUITheme.hairline, lineWidth: 1)
        }
    }

    private func errorRow(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                composer.dismissError(for: target)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .font(.caption)
        .foregroundStyle(.orange)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("Markdown · ⌘↩ to send")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            if composer.isSending(target) {
                ProgressView()
                    .controlSize(.small)
            }
            Button("Send", action: send)
                .controlSize(.small)
                .disabled(!composer.canSend(target))
                // Only the focused box answers ⌘↩, so two boxes on screen
                // never fight over the shortcut.
                .keyboardShortcut(isFocused ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .help("Send reply (⌘↩)")
        }
    }

    private func send() {
        guard composer.canSend(target) else {
            return
        }
        let composer = composer
        let target = target
        // Not tied to the view: switching notifications must not cancel it.
        Task { await composer.send(target) }
    }
}
