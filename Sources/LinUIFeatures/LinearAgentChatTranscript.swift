import LinUICore
import SwiftUI

struct LinearAgentChatTranscript<Header: View>: View {
    var session: LinearAgentSession
    var store: LinearAgentSessionsStore
    var pullRequest: IssueAttachment?
    var openReview: (IssueAttachment) -> Void
    var send: (String) -> Void
    var focusReply: () -> Void
    @ViewBuilder var header: () -> Header

    private enum ScrollTarget {
        case bottom
    }

    var body: some View {
        let detail = store.details[session.id]
        let sent = store.sentMessages[session.id] ?? []
        let rows = LinearAgentChat.rows(detail: detail, sent: sent, viewerID: store.viewerID)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    header()
                        .padding(.bottom, 8)
                    if detail == nil, rows.isEmpty {
                        if let error = store.errorMessage {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(LinUITheme.warning)
                        } else {
                            ProgressView("Loading session activity…").controlSize(.small)
                        }
                    } else if rows.isEmpty {
                        Text("No activity yet.").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(rows) { row in
                        chatRow(row, detail: detail)
                            .padding(.top, row.startsGroup ? 9 : 0)
                    }
                    if let pullRequest {
                        IssueAgentPullRequest(attachment: pullRequest, open: { openReview(pullRequest) })
                            .id(pullRequest.id)
                            .padding(.leading, 32)
                            .padding(.trailing, 28)
                    }
                    Color.clear.frame(height: 1).id(ScrollTarget.bottom)
                }
                .padding(12)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("linear-agent-chat-transcript")
            }
            .onChange(of: rows.map(\.id), initial: true) {
                proxy.scrollTo(ScrollTarget.bottom, anchor: .bottom)
            }
            .onChange(of: rows.last?.activities.last) {
                proxy.scrollTo(ScrollTarget.bottom, anchor: .bottom)
            }
        }
        .id(session.id)
    }

    @ViewBuilder
    private func chatRow(_ row: LinearAgentChat.Row, detail: LinearAgentSessionDetail?) -> some View {
        if let activity = row.activities.first {
            switch row.side {
            case .agent:
                HStack(alignment: .top, spacing: 8) {
                    if row.startsGroup {
                        AvatarView(person: session.agent, size: 24).accessibilityHidden(true)
                    } else {
                        Color.clear.frame(width: 24, height: 1)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        if row.startsGroup {
                            Text(session.agent.displayName).font(.caption.weight(.semibold))
                        }
                        if row.isThinking {
                            thinking(row.activities)
                        } else {
                            agentMessage(activity, detail: detail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.trailing, 28)
            case .user:
                bubble(activity, tint: LinUITheme.accent.opacity(0.13))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.leading, 52)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Your message")
            case .system:
                Label(systemTitle(activity), systemImage: "stop.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(timestamp(activity))
            }
        }
    }

    private func thinking(_ activities: [LinearAgentActivity]) -> some View {
        DisclosureGroup("Thinking · \(activities.count) \(activities.count == 1 ? "step" : "steps")") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(activities) { activity in
                    AgentActivityRow(activity: activity)
                        .help(timestamp(activity))
                }
            }
            .padding(.top, 5)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
        .help(activities.first.map(timestamp) ?? "")
    }

    @ViewBuilder
    private func agentMessage(
        _ activity: LinearAgentActivity,
        detail: LinearAgentSessionDetail?
    ) -> some View {
        if case let .elicitation(question) = activity.content {
            VStack(alignment: .leading, spacing: 6) {
                AgentActivityRow(activity: activity)
                if detail?.openQuestion?.id == activity.id {
                    let answers = IssueAgentSessions.answers(in: question)
                    if !answers.isEmpty {
                        FlowLayout(spacing: 8) {
                            ForEach(answers, id: \.self) { answer in
                                Button(answer) { send(answer) }
                            }
                            Button("Write a reply…", action: focusReply)
                        }
                        .disabled(replyDisabled)
                    }
                }
            }
            .help(timestamp(activity))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                bubble(activity, tint: LinUITheme.card)
                if detail?.latestError?.id == activity.id {
                    Button("Reply and retry…", action: focusReply).disabled(replyDisabled)
                }
            }
        }
    }

    private var replyDisabled: Bool {
        store.replyUnavailableReason(for: session) != nil || store.replyStatus == .sending
    }

    private func bubble(_ activity: LinearAgentActivity, tint: Color) -> some View {
        AgentActivityRow(activity: activity)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(tint, in: RoundedRectangle(cornerRadius: 9))
            .help(timestamp(activity))
    }

    private func timestamp(_ activity: LinearAgentActivity) -> String {
        activity.createdAt.formatted(date: .abbreviated, time: .shortened)
    }

    private func systemTitle(_ activity: LinearAgentActivity) -> String {
        if case .response("Canceled in Linear") = activity.content {
            return "Canceled in Linear"
        }
        return "Asked to stop"
    }
}
