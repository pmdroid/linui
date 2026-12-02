// The menu bar extra is macOS-only; iOS has no menu bar.
#if os(macOS)
    import LinUIAgent
    import LinUICore
    import SwiftUI

    /// What the popover asks the app to do. The app target owns windows and
    /// AppKit, so it supplies these.
    public struct MenuBarActions {
        /// Opens the main window on a notification, opening a window if every
        /// window is closed.
        public var openItem: @MainActor (InboxItem.ID) -> Void
        /// Brings the main window forward, opening it if it was closed.
        public var openApp: @MainActor () -> Void
        public var openSettings: @MainActor () -> Void
        public var quit: @MainActor () -> Void
        /// Opens or closes the Agent sessions panel (⌥⌘A). Nil hides the entry.
        public var toggleAgentSessions: (@MainActor () -> Void)?

        public init(
            openItem: @escaping @MainActor (InboxItem.ID) -> Void,
            openApp: @escaping @MainActor () -> Void,
            openSettings: @escaping @MainActor () -> Void,
            quit: @escaping @MainActor () -> Void,
            toggleAgentSessions: (@MainActor () -> Void)? = nil
        ) {
            self.openItem = openItem
            self.openApp = openApp
            self.openSettings = openSettings
            self.quit = quit
            self.toggleAgentSessions = toggleAgentSessions
        }
    }

    /// The menu bar icon: an inbox tray plus the unread total.
    public struct MenuBarLabel: View {
        private let inbox: AppInbox

        public init(inbox: AppInbox) {
            self.inbox = inbox
        }

        public var body: some View {
            let unread = inbox.unreadCount
            HStack(spacing: 3) {
                Image(systemName: unread > 0 ? "tray.full.fill" : "tray")
                if let badge = MenuBarFeed.badgeText(unreadCount: unread) {
                    Text(badge)
                        .monospacedDigit()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MenuBarFeed.accessibilityLabel(unreadCount: unread))
        }
    }

    /// The menu bar popover: the newest unread notifications with an All /
    /// Mentions / Reviews filter, Mark all read, and Open LinUI (⌘O). Read rows
    /// are left out (the main window still lists them). Clicking a row opens
    /// the main window on it.
    public struct MenuBarPopover: View {
        private let inbox: AppInbox
        private let actions: MenuBarActions
        /// The running Linear agent sessions next to the Agent sessions entry.
        private let agentSessions: AgentSessionsCenter?
        @AppStorage("menuBar.filter") private var filter = MenuBarFilter.all

        public init(inbox: AppInbox, actions: MenuBarActions, agentSessions: AgentSessionsCenter? = nil) {
            self.inbox = inbox
            self.actions = actions
            self.agentSessions = agentSessions
        }

        public var body: some View {
            MenuBarPanel(
                unreadCount: unreadInFilter,
                filter: $filter,
                canMarkAllRead: unreadInFilter > 0 && inbox.controller != nil,
                errorMessage: errorMessage,
                status: inbox.sync?.status,
                onMarkAllRead: markAllRead,
                onRefresh: inbox.sync == nil ? nil : refresh,
                actions: actions,
                runningAgentSessions: agentSessions?.runningCount ?? 0
            ) {
                content
            }
            // No forced color scheme: the menu bar extra's window follows the
            // system appearance, and the theme colors follow it with it.
            .onAppear {
                guard let sync = inbox.sync,
                      MenuBarFeed.shouldRefreshOnOpen(lastSyncedAt: sync.status.lastSyncedAt, now: .now)
                else {
                    return
                }
                sync.refreshNow()
            }
        }

        /// The shared controller's rows, so read changes show here, in the badge
        /// and in the window at the same moment, including ones still on their
        /// way to Linear or settling against stale polls. Rows the inbox rules
        /// mute, rows of muted or hidden projects, and archived or snoozed rows
        /// are left out, like in the sidebar's unread counts.
        private var items: [InboxItem] {
            inbox.controller?.attentionItems ?? []
        }

        private var unreadInFilter: Int {
            MenuBarFeed.unreadCount(items, filter: filter)
        }

        private var errorMessage: String? {
            if let failure = inbox.controller?.lastFailure {
                return failure.message
            }
            if case let .failed(message, _)? = inbox.sync?.status.phase {
                return message
            }
            return nil
        }

        @ViewBuilder private var content: some View {
            switch inbox.session.state {
            case .restoring:
                placeholder {
                    ProgressView()
                        .controlSize(.small)
                }
            case .signedOut:
                placeholder {
                    emptyState(
                        "Not signed in",
                        symbol: "person.crop.circle.badge.questionmark",
                        detail: "Open LinUI to sign in to Linear."
                    )
                }
            case .signedIn, .sampleWorkspace:
                let latest = MenuBarFeed.latest(items, filter: filter)
                let workspaceID = inbox.workspace?.id ?? LinearAccount.sample.workspaceID
                if inbox.controller == nil {
                    placeholder {
                        ProgressView()
                            .controlSize(.small)
                    }
                } else {
                    MenuBarFeedList(
                        latest: latest,
                        current: items,
                        filter: filter,
                        groupingKey: InboxGrouping.preferenceKey(workspaceID: workspaceID),
                        linkedIssues: linkedIssues,
                        suggestions: inbox.reviewBadges?.badges ?? [:],
                        onOpen: actions.openItem,
                        onOpenApp: actions.openApp
                    )
                    .id(workspaceID)
                }
            }
        }

        private var linkedIssues: [PullRequestKey: LinkedIssue] {
            if let workspaceReviews = inbox.reviewSync {
                return workspaceReviews.linkedIssuesByPullRequest
            }
            guard inbox.workspace == nil else {
                return [:]
            }
            return SampleWorkspace.reviewQueue(seen: ReviewSeenMarks()).linkedIssuesByPullRequest
        }

        private func placeholder(@ViewBuilder _ content: () -> some View) -> some View {
            content()
                .frame(maxWidth: .infinity, minHeight: 160)
        }

        private func emptyState(_ title: String, symbol: String, detail: String?) -> some View {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(LinUITheme.secondaryText)
                Text(title)
                    .font(.subheadline.weight(.medium))
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(LinUITheme.secondaryText)
                }
            }
        }

        private func markAllRead() {
            guard let controller = inbox.controller else {
                return
            }
            _ = controller.markRead(ids: MenuBarFeed.unreadIDs(controller.attentionItems, filter: filter))
        }

        private func refresh() {
            inbox.sync?.refreshNow()
        }
    }

#endif
