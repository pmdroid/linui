import LinUICore
import SwiftUI

/// The floating Agent sessions panel (⌥⌘A): a header, the Linear agents and
/// Local agent tabs, and the selected tab. The app hosts it in a
/// non-activating `NSPanel` (`AgentSessionsPanelController`).
public struct AgentSessionsPanel: View {
    @Bindable private var center: AgentSessionsCenter

    public init(center: AgentSessionsCenter) {
        _center = Bindable(center)
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            Divider().overlay(LinUITheme.hairline)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 360, idealWidth: 420, minHeight: 420, idealHeight: 640)
        .background(LinUITheme.list)
        .onChange(of: center.tab) { (_: AgentSessionsTab, _: AgentSessionsTab) in
            center.tabChanged()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(LinUITheme.accent)
            Text("Agent sessions")
                .font(.headline)
            Text("⌥⌘A")
                .font(.caption.monospaced())
                .foregroundStyle(LinUITheme.secondaryText)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(LinUITheme.hairline))
                .accessibilityLabel("Shortcut: Option Command A")
            Spacer()
            Text(center.tab == .linear ? "Workspace" : "This Mac")
                .font(.caption)
                .foregroundStyle(LinUITheme.secondaryText)
            Toggle(isOn: $center.keepsPanelOnTop) {
                Image(systemName: center.keepsPanelOnTop ? "pin.fill" : "pin")
            }
            .toggleStyle(.button)
            .buttonStyle(.borderless)
            .help(center.keepsPanelOnTop ? "Stop keeping the panel on top" : "Keep the panel on top")
            .accessibilityLabel("Keep on top")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var tabBar: some View {
        HStack(spacing: 16) {
            ForEach(AgentSessionsTab.allCases) { tab in
                Button {
                    center.tab = tab
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.title)
                            .font(.callout.weight(center.tab == tab ? .semibold : .regular))
                        if tab == .linear, center.runningCount > 0 {
                            Text("\(center.runningCount)")
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .background(Capsule().fill(LinUITheme.accentFill))
                                .accessibilityLabel("\(center.runningCount) running")
                        }
                    }
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) {
                        if center.tab == tab {
                            Rectangle()
                                .fill(LinUITheme.accent)
                                .frame(height: 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(center.tab == tab ? Color.primary : LinUITheme.secondaryText)
                .accessibilityAddTraits(center.tab == tab ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder private var content: some View {
        switch center.tab {
        case .linear:
            if let store = center.linear {
                LinearAgentsTab(center: center, store: store)
            } else {
                ContentUnavailableView(
                    "Not signed in",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("Sign in to Linear to watch the agents working on your issues.")
                )
            }
        case .local:
            LocalAgentTab()
        }
    }
}

/// The Local agent tab: Codex runs LinUI starts itself (triage, Guides,
/// review suggestions). Their transcripts are not recorded yet.
struct LocalAgentTab: View {
    var body: some View {
        ContentUnavailableView(
            "No local agent runs",
            systemImage: "desktopcomputer",
            description: Text(
                "Triage, Guide and review suggestion runs on this Mac will show here. "
                    + "Agents delegated in Linear are on the Linear agents tab."
            )
        )
    }
}

/// The toolbar's agent indicator: a sparkle, plus the number of Linear
/// sessions running when there are any. Opens and closes the panel.
public struct AgentSessionsToolbarButton: View {
    private let center: AgentSessionsCenter

    public init(center: AgentSessionsCenter) {
        self.center = center
    }

    public var body: some View {
        let running = center.runningCount
        Button {
            center.togglePanel()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: running > 0 ? "sparkles" : "sparkle")
                if running > 0 {
                    Text("\(running)")
                        .monospacedDigit()
                }
            }
            .foregroundStyle(running > 0 ? LinUITheme.accent : Color.primary)
        }
        .help(running > 0
            ? "\(running) agent session\(running == 1 ? "" : "s") running. Show agent sessions (⌥⌘A)"
            : "Show agent sessions (⌥⌘A)")
        .accessibilityLabel(running > 0 ? "Agent sessions, \(running) running" : "Agent sessions")
    }
}

/// "Paws working" on an issue an agent is working on; opens the panel on
/// that session.
struct AgentWorkingChip: View {
    var issueID: String?
    @Environment(AgentSessionsCenter.self) private var center: AgentSessionsCenter?

    var body: some View {
        if let center, let session = center.runningSession(forIssueID: issueID) {
            let asking = session.status == .awaitingInput
            Button {
                center.showPanel(selecting: session.id)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                    Text(asking ? "\(session.agent.displayName) needs input" :
                        "\(session.agent.displayName) working")
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule()
                    .fill((asking ? LinUITheme.tint(.yellow) : LinUITheme.accent).opacity(0.14)))
                .foregroundStyle(asking ? LinUITheme.tint(.yellow) : LinUITheme.accent)
            }
            .buttonStyle(.plain)
            .help("Show \(session.agent.displayName)'s session")
        }
    }
}
