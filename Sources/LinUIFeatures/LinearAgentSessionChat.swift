import LinUICore
import SwiftUI

struct LinearAgentSessionChat<Header: View, Footer: View>: View {
    var store: LinearAgentSessionsStore
    var session: LinearAgentSession
    var pullRequest: IssueAttachment?
    @ViewBuilder var header: () -> Header
    @ViewBuilder var footer: () -> Footer
    @State private var draft = ""
    @FocusState private var replyFocused: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            LinearAgentChatTranscript(
                session: session,
                store: store,
                pullRequest: pullRequest,
                openReview: { openURL($0.url) },
                send: send,
                focusReply: { replyFocused = true },
                header: header
            )
            .frame(maxHeight: .infinity)
            Divider().overlay(LinUITheme.hairline)
            VStack(alignment: .leading, spacing: 8) {
                replyField
                footer()
            }
            .padding(12)
        }
    }

    @ViewBuilder private var replyField: some View {
        if let reason = store.replyUnavailableReason(for: session) {
            Text(reason)
                .font(.caption)
                .foregroundStyle(LinUITheme.secondaryText)
        } else {
            HStack(spacing: 6) {
                TextField("Reply to \(session.agent.displayName)…", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1 ... 4)
                    .focused($replyFocused)
                    .onSubmit { send(draft) }
                    .disabled(store.replyStatus == .sending)
                if store.replyStatus == .sending {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("Send") { send(draft) }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Post as a comment in the session's thread (⌘↩)")
                }
            }
            if case let .failed(message) = store.replyStatus(for: session.id) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(LinUITheme.warning)
            }
        }
    }

    private func send(_ text: String) {
        let sessionID = session.id
        Task {
            if await store.sendReply(text, to: sessionID), store.selectedID == sessionID, draft == text {
                draft = ""
            }
        }
    }
}
