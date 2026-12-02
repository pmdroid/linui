import LinUICore
import SwiftUI

#if os(macOS)
    import LinUIAgent

    public struct AgentSessionsPanelActions {
        /// Brings the inbox window forward.
        public var openInbox: @MainActor () -> Void
        public var copy: @MainActor (String) -> Void
        public var openSettings: @MainActor () -> Void

        public init(
            openInbox: @escaping @MainActor () -> Void,
            copy: @escaping @MainActor (String) -> Void,
            openSettings: @escaping @MainActor () -> Void
        ) {
            self.openInbox = openInbox
            self.copy = copy
            self.openSettings = openSettings
        }

        /// Does nothing, for previews and snapshots.
        public static var none: AgentSessionsPanelActions {
            AgentSessionsPanelActions(openInbox: {}, copy: { _ in }, openSettings: {})
        }
    }

    /// The floating Agent sessions panel (⌥⌘A): a header, the Linear agents and
    /// Local agent tabs, and the selected tab. The app hosts it in a
    /// non-activating `NSPanel` (`AgentSessionsPanelController`).
    public struct AgentSessionsPanel: View {
        @Bindable private var center: AgentSessionsCenter

        private let inbox: AppInbox
        private let actions: AgentSessionsPanelActions

        public init(center: AgentSessionsCenter, inbox: AppInbox, actions: AgentSessionsPanelActions) {
            _center = Bindable(center)
            self.inbox = inbox
            self.actions = actions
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
                    .lineLimit(1)
                Text("⌥⌘A")
                    .font(.caption.monospaced())
                    .foregroundStyle(LinUITheme.secondaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(LinUITheme.hairline))
                    .accessibilityLabel("Shortcut: Option Command A")
                Spacer()
                Text(center.tab == .linear ? "Workspace" : inbox.agent.settings.backend.title)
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
                    let running = tab == .linear ? center.linearRunningCount : center.localRunningCount
                    Button {
                        center.tab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Text(tab.title)
                                .font(.callout.weight(center.tab == tab ? .semibold : .regular))
                            if running > 0 {
                                Text("\(running)")
                                    .font(.caption2.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .background(Capsule().fill(LinUITheme.accentFill))
                                    .accessibilityLabel("\(running) running")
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
                LocalAgentSessionsView(
                    runs: inbox.agentRuns,
                    offReason: AgentOffReason.resolve(for: inbox.agent.settings),
                    actions: actions
                )
            }
        }
    }

    struct AgentSessionsMessage<Accessory: View>: View {
        let systemImage: String
        let title: String
        let detail: String
        @ViewBuilder var accessory: Accessory

        var body: some View {
            VStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(LinUITheme.secondaryText)
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(LinUITheme.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                accessory
            }
            .padding(24)
            .frame(maxWidth: 360)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    extension AgentSessionsMessage where Accessory == EmptyView {
        init(systemImage: String, title: String, detail: String) {
            self.init(systemImage: systemImage, title: title, detail: detail) {
                EmptyView()
            }
        }
    }

#endif

/// The toolbar's agent indicator: a sparkle, plus the number of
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
