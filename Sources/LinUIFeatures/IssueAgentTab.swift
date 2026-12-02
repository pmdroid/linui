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
                let others = sessions.filter {
                    $0.isRunning && $0.id != selected
                        .id && ($0.agent.id != selected.agent.id || !selected.isRunning)
                }
                sessionView(selected, store: store, primary: true)
                ForEach(others) { session in
                    sessionView(session, store: store, primary: false)
                }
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
        store: LinearAgentSessionsStore,
        primary: Bool
    ) -> some View {
        IssueAgentSessionView(
            session: session,
            detail: store.details[session.id],
            issue: issue,
            store: store,
            openReview: openReview,
            menu: primary ? sessionMenu : nil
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
    var detail: LinearAgentSessionDetail?
    var issue: IssueDetail
    var store: LinearAgentSessionsStore
    var openReview: (IssueAttachment) -> Void
    var menu: IssueAgentSessionMenu?

    @State private var draft = ""
    @State private var showAll = false
    @State private var lastAttempt: String?
    private enum ReplyLocation: Hashable {
        case question, bottom
    }

    @FocusState private var replyFocus: ReplyLocation?

    private var replyReason: String? {
        store.replyUnavailableReason(for: session)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            summary
            if let error = detail?.latestError, session.issueStatus == .error {
                VStack(alignment: .leading, spacing: 6) {
                    AgentActivityRow(activity: error)
                        .id(error.id)
                    Button("Reply and retry…") { replyFocus = .bottom }
                        .disabled(replyReason != nil)
                }
                .issueAgentCard(tint: LinUITheme.tint(.red))
            }
            if session.issueStatus == .stale {
                Text("No activity for a while. Reply to wake it, or remove the delegate.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if session.issueStatus == .awaitingInput, let activity = detail?.openQuestion,
               case let .elicitation(question) = activity.content
            {
                questionCard(question, askedAt: activity.createdAt)
                    .id(activity.id)
            }
            timeline
            if let attachment = IssueAgentPullRequest.attachment(session: session, issue: issue) {
                IssueAgentPullRequest(attachment: attachment, open: { openReview(attachment) })
                    .id(attachment.id)
            }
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

    private func questionCard(_ question: String, askedAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Needs your input")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(LinUITheme.tint(.yellow))
                Text("Asked \(RelativeTime.string(from: askedAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            MarkdownView(document: MarkdownDocument(parsing: question), font: .callout)
            let answers = IssueAgentSessions.answers(in: question)
            if answers.isEmpty {
                replyField(at: .question)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(answers, id: \.self) { answer in
                        Button(answer) { send(answer) }
                    }
                    Button("Write a reply…") { replyFocus = .bottom }
                }
                .disabled(replyReason != nil || store.replyStatus == .sending)
            }
        }
        .issueAgentCard(tint: LinUITheme.tint(.yellow))
    }

    private var timeline: some View {
        let questionID = session.issueStatus == .awaitingInput ? detail?.openQuestion?.id : nil
        let errorID = session.issueStatus == .error ? detail?.latestError?.id : nil
        let entries = detail?.timeline.filter { $0.id != questionID && $0.id != errorID } ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Activity").font(.callout.weight(.semibold))
                Spacer()
                if entries.count > 12 || entries.contains(where: {
                    if case .thought = $0.content {
                        return true
                    }
                    return false
                }) {
                    Button(showAll ? "Show less" : "Show all") { showAll.toggle() }
                        .buttonStyle(.borderless)
                }
            }
            if detail == nil {
                ProgressView().controlSize(.small).accessibilityLabel("Loading session activity")
            } else if entries.isEmpty {
                Text("No activity yet.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(showAll ? entries : Array(entries.suffix(12))) { activity in
                HStack(alignment: .top, spacing: 10) {
                    Text(activity.createdAt, style: .time)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 55, alignment: .leading)
                    AgentActivityRow(activity: activity, showsThoughts: showAll)
                }
                .id(activity.id)
            }
        }
        .issueAgentCard()
    }

    private var replyBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            replyField(at: .bottom)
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

    private func replyField(at location: ReplyLocation) -> some View {
        HStack {
            TextField(
                "Reply to \(session.agent.displayName) in the session thread…",
                text: $draft,
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .focused($replyFocus, equals: location)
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
