#if os(macOS)
    import LinUICore
    import SwiftUI

    struct AgentSessionOverviewDetail: View {
        var store: LinearAgentSessionsStore
        var session: LinearAgentSession
        var now: Date
        var close: () -> Void
        var openIssue: () -> Void
        @Environment(\.openURL) private var openURL

        var body: some View {
            VStack(spacing: 0) {
                header
                Divider().overlay(LinUITheme.hairline)
                HStack(spacing: 0) {
                    LinearAgentSessionChat(store: store, session: session) {
                        EmptyView()
                    } footer: {
                        EmptyView()
                    }
                    .frame(maxWidth: .infinity)
                    Divider().overlay(LinUITheme.hairline)
                    inspector
                        .frame(width: 210)
                }
            }
            .background(LinUITheme.detail)
        }

        private var header: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: close) {
                        Label("Back to overview", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Back to overview")
                    if let issue = session.issue {
                        Text(issue.project.map { "\($0.name) › \(issue.identifier)" } ?? issue.identifier)
                            .font(.callout)
                            .foregroundStyle(LinUITheme.secondaryText)
                    }
                }
                Text(session.subtitle ?? "Session without an issue")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        metadata
                        Spacer(minLength: 12)
                        actions
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        metadata
                        actions
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }

        private var metadata: some View {
            let start = session.startedAt ?? session.createdAt
            return HStack(spacing: 8) {
                AgentStatusPill(status: session.issueStatus, activeTint: LinUITheme.tint(.blue))
                Text(session.agent.displayName)
                    .lineLimit(1)
                if session.startedAt != nil || session.status != .pending {
                    Text("Started \(RelativeTime.string(from: start, now: now, style: .sentence))")
                        .help(start.formatted())
                }
            }
            .font(.callout)
            .foregroundStyle(LinUITheme.secondaryText)
        }

        private var actions: some View {
            HStack(spacing: 8) {
                Button("Open issue", action: openIssue)
                    .disabled(session.issue == nil)
                Button("Open in Linear") {
                    if let url = session.url ?? session.issue?.url {
                        openURL(url)
                    }
                }
                .disabled(session.url == nil && session.issue?.url == nil)
                if session.isRunning, let url = session.url {
                    Button("Stop in Linear") { openURL(url) }
                        .help("Open the session in Linear to stop the agent")
                        .accessibilityHint("Opens Linear, where you can stop the agent")
                }
            }
            .fixedSize()
        }

        private var inspector: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    AgentPlanView(steps: session.plan, showsCard: false)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("LINKS")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(LinUITheme.secondaryText)
                            .accessibilityAddTraits(.isHeader)
                        if session.externalLinks.isEmpty {
                            Text("No links yet")
                                .font(.callout)
                                .foregroundStyle(LinUITheme.secondaryText)
                        }
                        ForEach(Array(session.externalLinks.enumerated()), id: \.offset) { _, link in
                            Link(link.label.isEmpty ? link.title : link.label, destination: link.url)
                                .font(.callout)
                                .help(link.url.absoluteString)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(LinUITheme.list)
        }
    }
#endif
