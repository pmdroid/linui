import LinUICore
import SwiftUI

struct IssueAgentTab: View {
    var issue: IssueDetail
    var delegate: Person?
    var sessions: [LinearAgentSession]
    var store: LinearAgentSessionsStore?
    @Binding var selectedID: String?
    var notificationPending: Bool
    var openReview: (IssueAttachment) -> Void

    #if os(macOS)
        @Environment(\.controlActiveState) private var activeState
    #else
        @Environment(\.scenePhase) private var scenePhase
    #endif

    private var isFocused: Bool {
        #if os(macOS)
            activeState == .key
        #else
            scenePhase == .active
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !notificationPending,
               let selected = selectedSession,
               let store
            {
                sessionView(selected, store: store)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    if let delegate {
                        HStack(spacing: 8) {
                            AvatarView(person: delegate, size: 28)
                            Text("Delegated to \(delegate.displayName)").font(.headline)
                            AgentStatusPill(status: .pending)
                        }
                    }
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinUITheme.hairline)
                        .frame(width: 160, height: 8)
                        .accessibilityLabel("Waiting for session")
                    TextField("Reply in the session thread…", text: .constant(""))
                        .disabled(true)
                }
                .issueAgentCard()
            }
        }
    }

    private func sessionView(
        _ session: LinearAgentSession,
        store: LinearAgentSessionsStore
    ) -> some View {
        IssueAgentSessionView(
            session: session,
            issue: issue,
            store: store,
            openReview: openReview,
            menu: sessionMenu
        )
        .id(session.id)
        .task(id: isFocused) {
            if isFocused {
                await store.pollIssueSession(id: session.id)
            }
        }
    }

    private var selectedSession: LinearAgentSession? {
        if let selectedID {
            return sessions.first { $0.id == selectedID }
        }
        return IssueAgentSessions.selected(from: sessions)
    }

    private var sessionMenu: IssueAgentSessionMenu? {
        guard sessions.count > 1, let selected = IssueAgentSessions.selected(
                  from: sessions,
                  preferredID: selectedID
              ),
              let index = sessions.firstIndex(where: { $0.id == selected.id })
        else { return nil }
        return IssueAgentSessionMenu(sessions: sessions, index: index, selectedID: $selectedID)
    }
}

private struct IssueAgentSessionMenu: View {
    var sessions: [LinearAgentSession]
    var index: Int
    @Binding var selectedID: String?

    var body: some View {
        Menu("Session \(index + 1) of \(sessions.count)") {
            ForEach(sessions) { session in
                Button(
                    "\(session.agent.displayName) · \(session.issueStatus.title) · \(session.createdAt.formatted())"
                ) {
                    selectedID = session.id
                }
            }
        }
        .fixedSize()
    }
}

private struct IssueAgentSessionView: View {
    var session: LinearAgentSession
    var issue: IssueDetail
    var store: LinearAgentSessionsStore
    var openReview: (IssueAttachment) -> Void
    var menu: IssueAgentSessionMenu?

    @State private var draft = ""
    @State private var lastAttempt: String?
    @FocusState private var replyFocused: Bool

    private var replyReason: String? {
        store.replyUnavailableReason(for: session)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            summary
            if session.issueStatus == .stale {
                Text("No activity for a while. Reply to wake it, or remove the delegate.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            LinearAgentChatTranscript(
                session: session,
                store: store,
                pullRequest: IssueAgentPullRequest.attachment(session: session, issue: issue),
                openReview: openReview,
                send: send,
                focusReply: { replyFocused = true }
            ) {
                EmptyView()
            }
            Divider()
            replyBox
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    identity
                    Spacer()
                    menu
                }
                VStack(alignment: .leading, spacing: 8) {
                    identity
                    menu
                }
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let start = session.startedAt ?? session.createdAt
                let elapsed = (session.endedAt ?? session.dismissedAt ?? context.date)
                    .timeIntervalSince(start)
                let duration = Self.duration(elapsed, units: 2)
                let updated = Self.duration(context.date.timeIntervalSince(session.updatedAt), units: 1)
                let started = start.formatted(date: .omitted, time: .shortened)
                Text("Started \(started) · \(duration) elapsed · Updated \(updated) ago")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !session.plan.isEmpty {
                let completed = session.plan.count { $0.status == .completed }
                ProgressView(value: Double(completed), total: Double(session.plan.count)) {
                    Text("Plan · \(completed) of \(session.plan.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tint(LinUITheme.tint(.purple))
            }
        }
        .issueAgentCard(tint: LinUITheme.tint(.purple))
    }

    private static func duration(_ seconds: TimeInterval, units: Int) -> String {
        Duration.seconds(max(0, Int(seconds))).formatted(
            .units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: units)
        )
    }

    private var identity: some View {
        HStack(spacing: 10) {
            AvatarView(person: session.agent, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(session.agent.displayName).font(.headline)
                    AgentStatusPill(status: session.issueStatus)
                }
                if let creator = session.creator {
                    Text("Delegated by \(creator.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var replyBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            replyField
            if let replyReason {
                Text(replyReason).font(.caption).foregroundStyle(.secondary)
                if session.threadCommentID == nil {
                    Link("Open in Linear", destination: session.url ?? issue.url).font(.caption)
                }
            } else if let lastAttempt, case let .failed(message) = store.replyStatus(for: session.id) {
                Text(message).font(.caption).foregroundStyle(LinUITheme.tint(.red))
                Button("Retry reply") { send(lastAttempt) }.buttonStyle(.borderless)
            }
        }
    }

    private var replyField: some View {
        HStack {
            TextField(
                "Reply to \(session.agent.displayName) in the session thread…",
                text: $draft,
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .focused($replyFocused)
            .lineLimit(1 ... 5)
            .disabled(replyReason != nil)
            Button("Send") { send(draft) }
                .disabled(replyReason != nil || store.replyStatus == .sending
                    || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func send(_ text: String) {
        lastAttempt = text
        Task {
            if await store.sendReply(text, to: session.id), draft == text {
                draft = ""
            }
        }
    }
}

extension View {
    func issueAgentCard(tint: Color? = nil) -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint?.opacity(0.08) ?? LinUITheme.card, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(tint?.opacity(0.4) ?? LinUITheme.hairline)
            }
    }
}
