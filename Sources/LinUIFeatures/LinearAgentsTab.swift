import LinUICore
import SwiftUI

/// The Agent sessions panel's Linear agents tab: the workspace's agent
/// sessions (Paws, Cursor, Codex, …), filtered on the client, and the
/// selected session's timeline, plan, links and reply box.
struct LinearAgentsTab: View {
    @Bindable var center: AgentSessionsCenter
    var store: LinearAgentSessionsStore

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider().overlay(LinUITheme.hairline)
            sessionList
            Divider().overlay(LinUITheme.hairline)
            if let session = store.selectedSession {
                LinearAgentSessionDetailView(store: store, session: session)
            } else {
                ContentUnavailableView(
                    "No session selected",
                    systemImage: "sparkles",
                    description: Text("Choose a session to follow the agent's work.")
                )
                .frame(maxHeight: .infinity)
            }
        }
        .onAppear(perform: selectFirstIfNeeded)
        .onChange(of: visible.map(\.id)) { (_: [String], _: [String]) in
            selectFirstIfNeeded()
        }
    }

    private var visible: [LinearAgentSession] {
        center.filter.apply(to: store.sessions, viewerID: store.viewerID, issueID: center.focusedIssueID)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Picker("Show", selection: $center.filter.scope) {
                ForEach(LinearAgentSessionFilter.Scope.allCases) { scope in
                    Text(scope.title).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Picker("Status", selection: $center.filter.status) {
                ForEach(LinearAgentSessionFilter.StatusFilter.allCases) { status in
                    Text(status.title).tag(status)
                }
            }
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 0)
            if store.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .help("Refreshing")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var sessionList: some View {
        let sessions = visible
        if sessions.isEmpty {
            VStack(spacing: 4) {
                Text(emptyTitle)
                    .font(.callout.weight(.medium))
                Text(emptyDetail)
                    .font(.caption)
                    .foregroundStyle(LinUITheme.secondaryText)
                    .multilineTextAlignment(.center)
                if let error = store.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(LinUITheme.warning)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(sessions) { session in
                        LinearAgentSessionRow(session: session, isSelected: session.id == store.selectedID) {
                            store.select(session.id)
                        }
                    }
                }
                .padding(6)
            }
            .frame(minHeight: 64, idealHeight: 180, maxHeight: 200)
            .fixedSize(horizontal: false, vertical: true)
            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(LinUITheme.warning)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
    }

    private var emptyTitle: String {
        store.lastRefreshedAt == nil && store.errorMessage == nil ? "Loading agent sessions…" : "No agent sessions"
    }

    private var emptyDetail: String {
        switch center.filter.scope {
        case .mine:
            "No agent is working on something you started."
        case .thisIssue:
            center.focusedIssueID == nil
                ? "Open an issue in the main window to see its agents."
                : "No agent has worked on this issue."
        case .workspace:
            "Delegate an issue to an agent in Linear, and its session shows here."
        }
    }

    /// Keeps a visible session selected, so the detail never shows a session
    /// the filter hides.
    private func selectFirstIfNeeded() {
        let ids = visible.map(\.id)
        if let selected = store.selectedID, ids.contains(selected) {
            return
        }
        store.select(ids.first)
    }
}

/// A list row: agent and issue, title, age, status pill.
struct LinearAgentSessionRow: View {
    var session: LinearAgentSession
    var isSelected: Bool
    var onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 8) {
                AvatarView(person: session.agent, size: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.headline)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if let subtitle = session.subtitle {
                            Text(subtitle)
                                .lineLimit(1)
                            Text("·")
                        }
                        Text(RelativeTime.string(from: session.updatedAt))
                            .fixedSize()
                    }
                    .font(.caption)
                    .foregroundStyle(LinUITheme.secondaryText)
                }
                Spacer(minLength: 4)
                AgentStatusPill(status: session.dismissedAt == nil ? session.status : .complete)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? LinUITheme.selectedFill : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The selected session: timeline, plan, then the reply box and links.
struct LinearAgentSessionDetailView: View {
    var store: LinearAgentSessionsStore
    var session: LinearAgentSession
    @State private var draft = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    timeline
                        .padding(12)
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomID)
                }
                .onChange(of: store.selectedDetail?.activities.count) { (_: Int?, _: Int?) in
                    proxy.scrollTo(Self.bottomID, anchor: .bottom)
                }
            }
            Divider().overlay(LinUITheme.hairline)
            footer
        }
        .onChange(of: session.id) { (_: String, _: String) in
            draft = ""
        }
    }

    private static let bottomID = "agent-session-bottom"

    @ViewBuilder private var timeline: some View {
        let activities = store.selectedDetail?.timeline ?? []
        // The open question goes last, under the plan, as Linear shows it.
        let question = session.status == .awaitingInput ? activities.last.flatMap(Self.question(in:)) : nil
        let shown = question == nil ? activities : Array(activities.dropLast())
        VStack(alignment: .leading, spacing: 10) {
            if store.selectedDetail == nil {
                ProgressView("Loading the session…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            } else if activities.isEmpty {
                Text(session.summary ?? "The agent hasn't posted anything yet.")
                    .font(.callout)
                    .foregroundStyle(LinUITheme.secondaryText)
            }
            ForEach(shown) { activity in
                AgentActivityRow(activity: activity)
            }
            if !session.plan.isEmpty {
                AgentPlanView(steps: session.plan)
            }
            if let question {
                AgentQuestionBox(text: question)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func question(in activity: LinearAgentActivity) -> String? {
        if case let .elicitation(body) = activity.content {
            return body
        }
        return nil
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            replyField
            HStack(spacing: 8) {
                if let url = session.url {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Open in Linear", systemImage: "arrow.up.right.square")
                    }
                    .help(session.isRunning
                        ? "Open the session in Linear, where you can also stop the agent"
                        : "Open the session in Linear")
                }
                Spacer(minLength: 0)
                ForEach(session.pullRequestLinks, id: \.url) { link in
                    Button(link.title) {
                        openURL(link.url)
                    }
                    .help(link.url.absoluteString)
                }
            }
            .controlSize(.small)
            if session.isRunning {
                // Linear has no public API to stop or dismiss a session for a
                // user token (PAS-3087), so Stop lives in Linear.
                Text("To stop the agent, open the session in Linear.")
                    .font(.caption)
                    .foregroundStyle(LinUITheme.secondaryText)
            }
        }
        .padding(12)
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
                    .onSubmit(send)
                    .disabled(store.replyStatus == .sending)
                if store.replyStatus == .sending {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("Send", action: send)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Post as a comment in the session's thread (⌘↩)")
                }
            }
            if case let .failed(message) = store.replyStatus {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(LinUITheme.warning)
            }
        }
    }

    private func send() {
        let text = draft
        let sessionID = session.id
        Task {
            if await store.sendReply(text, to: sessionID) {
                draft = ""
            }
        }
    }
}
