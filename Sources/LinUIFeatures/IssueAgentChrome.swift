import LinUICore
import SwiftUI

struct IssueAgentTabLabel: View {
    var sessions: [LinearAgentSession]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let working = sessions.contains { $0.issueStatus == .active }
        let awaiting = sessions.count { $0.issueStatus == .awaitingInput }
        HStack(spacing: 5) {
            Image(systemName: "pawprint.fill")
                .foregroundStyle(LinUITheme.tint(.purple))
                .symbolEffect(.pulse, isActive: working && !reduceMotion)
                .accessibilityHidden(true)
            Text("Agent")
                .foregroundStyle(working ? LinUITheme.tint(.purple) : Color.primary)
            if awaiting > 0 {
                Text(awaiting, format: .number)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LinUITheme.tint(.yellow))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(LinUITheme.tint(.yellow).opacity(0.16), in: Capsule())
                    .accessibilityLabel("\(awaiting) awaiting input")
            }
        }
    }
}

struct IssueAgentOverview: View {
    var session: LinearAgentSession?
    var delegate: Person?
    var open: (String?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "pawprint.fill").foregroundStyle(LinUITheme.tint(.purple))
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(title(at: context.date))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("View") { open(session?.id) }
                .buttonStyle(.borderless)
                .accessibilityLabel("View agent session")
        }
        .font(.callout)
        .issueAgentCard(tint: LinUITheme.tint(.purple))
    }

    private func title(at date: Date) -> String {
        guard let session else {
            return delegate.map { "Delegated to \($0.displayName)" } ?? "Agent sessions"
        }
        let name = session.agent.displayName
        switch session.issueStatus {
        case .active:
            let minutes = max(0, Int(date.timeIntervalSince(session.startedAt ?? session.createdAt) / 60))
            return "\(name) is working · \(minutes) min"
        case .awaitingInput:
            return "\(name) needs input"
        default:
            return "\(name) · \(session.issueStatus.title)"
        }
    }
}

struct IssueAgentInspector: View {
    var delegate: Person?
    var sessions: [LinearAgentSession]
    var canRemove: Bool
    var open: (String) -> Void
    var remove: () async throws -> Void

    @State private var confirming = false
    @State private var removing = false
    @State private var failure: String?

    var body: some View {
        if let delegate {
            VStack(alignment: .leading, spacing: 4) {
                Text("Delegate").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    AvatarView(person: delegate, size: 18)
                    Text(delegate.displayName).font(.callout)
                    let status = IssueAgentSessions.selected(
                        from: sessions.filter { $0.agent.id == delegate.id }
                    )?.issueStatus ?? .pending
                    Circle()
                        .fill(AgentStatusPill(status: status).tint)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(status.title)
                }
            }
        }
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Agent sessions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                    Button {
                        open(session.id)
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(index + 1) · \(session.agent.displayName)").lineLimit(1)
                            Spacer(minLength: 0)
                            AgentStatusPill(status: session.issueStatus)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open session \(index + 1)")
                }
            }
        }
        if delegate != nil, canRemove {
            Button("Remove delegate…", role: .destructive) {
                failure = nil
                confirming = true
            }
            .disabled(removing)
            .alert("Remove delegate?", isPresented: $confirming) {
                Button("Remove delegate", role: .destructive, action: confirmRemoval)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removing the delegate cancels the session and closes its PR.")
            }
            if let failure {
                Text(failure).font(.caption).foregroundStyle(LinUITheme.tint(.red))
            }
        }
    }

    private func confirmRemoval() {
        removing = true
        Task {
            defer { removing = false }
            do {
                try await remove()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
