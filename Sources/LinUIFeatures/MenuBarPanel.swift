// The menu bar extra is macOS-only; iOS has no menu bar.
#if os(macOS)
    import LinUIAgent
    import LinUICore
    import SwiftUI

    /// The menu bar popover's layout: header (unread count, Mark all read,
    /// filter), the rows, an error line and the footer (sync status, More,
    /// Open LinUI). It holds no app state, so previews and snapshot tests
    /// render it without a signed-in inbox.
    ///
    /// Every color is a theme color or a system one, and none of them is
    /// forced to a color scheme: the popover follows the system appearance,
    /// Light or Dark.
    struct MenuBarPanel<Content: View>: View {
        var unreadCount: Int
        @Binding var filter: MenuBarFilter
        var canMarkAllRead: Bool
        var errorMessage: String?
        var status: SyncStatus?
        var onMarkAllRead: @MainActor () -> Void
        /// Nil disables Refresh Inbox.
        var onRefresh: (@MainActor () -> Void)?
        var actions: MenuBarActions
        /// Linear agent sessions that are active or awaiting input.
        var runningAgentSessions = 0
        @ViewBuilder var content: Content

        var body: some View {
            VStack(spacing: 0) {
                header
                Divider().overlay(LinUITheme.hairline)
                content
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(LinUITheme.warning)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                Divider().overlay(LinUITheme.hairline)
                footer
            }
            .frame(width: 380)
            .background(LinUITheme.list)
        }

        private var unreadSummary: String {
            unreadCount == 1 ? "1 unread" : "\(unreadCount) unread"
        }

        private var markAllHelp: String {
            switch filter {
            case .all:
                "Mark every unread notification as read"
            case .mentions:
                "Mark every unread mention as read"
            case .reviews:
                "Mark every unread review request as read"
            }
        }

        private var header: some View {
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Inbox")
                        .font(.headline)
                        .lineLimit(1)
                    Text(unreadSummary)
                        .font(.caption)
                        .foregroundStyle(LinUITheme.secondaryText)
                        .monospacedDigit()
                    Spacer()
                    Button("Mark all read", action: onMarkAllRead)
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.medium))
                        .disabled(!canMarkAllRead)
                        .help(markAllHelp)
                }
                Picker("Show", selection: $filter) {
                    ForEach(MenuBarFilter.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }

        private var footer: some View {
            HStack(spacing: 8) {
                if let status {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(status.label(now: context.date))
                            .font(.caption)
                            .foregroundStyle(LinUITheme.secondaryText)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                Spacer()
                if let toggleAgentSessions = actions.toggleAgentSessions {
                    agentSessionsButton(toggleAgentSessions)
                }
                Menu {
                    Button("Refresh Inbox") {
                        onRefresh?()
                    }
                    .disabled(onRefresh == nil)
                    Button("Settings…") {
                        actions.openSettings()
                    }
                    .keyboardShortcut(",", modifiers: .command)
                    Divider()
                    Button("Quit LinUI") {
                        actions.quit()
                    }
                    .keyboardShortcut("q", modifiers: .command)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
                Button {
                    actions.openApp()
                } label: {
                    HStack(spacing: 4) {
                        Text("Open LinUI")
                        Text("⌘O")
                            .foregroundStyle(LinUITheme.secondaryText)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                .help("Open the LinUI window")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    extension MenuBarPanel {
        /// Agent sessions (⌥⌘A), with the running count when agents work.
        func agentSessionsButton(_ action: @escaping @MainActor () -> Void) -> some View {
            Button {
                action()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: runningAgentSessions > 0 ? "sparkles" : "sparkle")
                    if runningAgentSessions > 0 {
                        Text("\(runningAgentSessions)")
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(runningAgentSessions > 0 ? LinUITheme.accent : LinUITheme.secondaryText)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("a", modifiers: [.option, .command])
            .help(runningAgentSessions > 0
                ? "Agent sessions: \(runningAgentSessions) running (⌥⌘A)"
                : "Agent sessions (⌥⌘A)")
            .accessibilityLabel(runningAgentSessions > 0
                ? "Agent sessions, \(runningAgentSessions) running"
                : "Agent sessions")
        }
    }

    /// The popover's rows. At most `MenuBarFeed.defaultLimit`, so no scroll
    /// view.
    struct MenuBarRowList: View {
        var items: [InboxItem]
        /// The review suggestion icon per row, as in the main window's list.
        var suggestions: [InboxItem.ID: ReviewSuggestionBadge] = [:]
        var onOpen: @MainActor (InboxItem.ID) -> Void

        var body: some View {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    MenuBarRow(
                        item: item,
                        projectColor: Self.projectColor(for: item),
                        suggestion: suggestions[item.id]
                    ) {
                        onOpen(item.id)
                    }
                }
            }
            .padding(.vertical, 4)
        }

        /// Linear's project color, as the sidebar's project dot uses it.
        static func projectColor(for item: InboxItem) -> Color {
            ProjectGlyph.normalizedHex(item.projectColor).flatMap { Color(hex: $0) } ?? .gray
        }
    }

    /// One notification in the popover. The whole row is the button. A pull
    /// request row with a cached review suggestion shows its verdict icon.
    struct MenuBarRow: View {
        var item: InboxItem
        var projectColor: Color
        var suggestion: ReviewSuggestionBadge?
        var onOpen: @MainActor () -> Void
        /// Internal so snapshot tests can draw a hovered row.
        @State var isHovered = false

        var body: some View {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 10) {
                    Circle()
                        .fill(item.isUnread ? LinUITheme.unread : Color.clear)
                        .frame(width: 7, height: 7)
                        .padding(.top, 9)
                        .accessibilityHidden(true)
                    AvatarView(person: item.actor, size: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(item.actor.displayName)
                                .font(.subheadline.weight(item.isUnread ? .semibold : .regular))
                                .lineLimit(1)
                            Text(item.eventLabel)
                                .font(.caption)
                                .foregroundStyle(LinUITheme.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(RelativeTime.string(from: item.createdAt))
                                .font(.caption)
                                .foregroundStyle(LinUITheme.secondaryText)
                            if let suggestion {
                                ReviewVerdictIcon(badge: suggestion)
                            }
                        }
                        HStack(spacing: 6) {
                            if let identifier = item.issueIdentifier {
                                Text(identifier)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LinUITheme.accent)
                            }
                            Text(item.title)
                                .font(.subheadline)
                                .foregroundStyle(item.isUnread ? Color.primary : LinUITheme.secondaryText)
                                .lineLimit(1)
                        }
                        if let project = item.projectName, !project.isEmpty {
                            ProjectTag(name: project, color: projectColor)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? LinUITheme.hover : Color.clear)
                        .padding(.horizontal, 4)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
            .accessibilityHint("Opens LinUI on this notification")
        }

        /// Internal so tests can check what VoiceOver reads, including the
        /// review suggestion.
        var accessibilityText: String {
            var parts = [item.isUnread ? "Unread" : "Read", "\(item.actor.displayName) \(item.eventLabel)"]
            if let identifier = item.issueIdentifier {
                parts.append(identifier)
            }
            parts.append(item.title)
            if let project = item.projectName, !project.isEmpty {
                parts.append("in \(project)")
            }
            if let suggestion {
                parts.append(suggestion.accessibilityLabel)
            }
            return parts.joined(separator: ", ")
        }
    }

    /// A project name in a small capsule, with the project's color dot.
    struct ProjectTag: View {
        var name: String
        var color: Color

        var body: some View {
            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(name)
                    .lineLimit(1)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(LinUITheme.secondaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(LinUITheme.tagFill))
        }
    }

    extension MenuBarActions {
        /// Does nothing, for previews and snapshot tests.
        static var inert: MenuBarActions {
            MenuBarActions(openItem: { _ in }, openApp: {}, openSettings: {}, quit: {})
        }
    }

    /// The popover with sample rows, for previews and snapshot tests. It
    /// lists the unread ones, like the popover.
    struct MenuBarPanelSample: View {
        @State var filter = MenuBarFilter.all
        var errorMessage: String?
        /// The inbox's rows. Pass them all read for "All caught up".
        var items: [InboxItem] = SampleWorkspace.items

        /// The rows the sample lists for `filter`.
        static func rows(_ items: [InboxItem], filter: MenuBarFilter) -> [InboxItem] {
            MenuBarFeed.latest(items, filter: filter)
        }

        var body: some View {
            let unread = MenuBarFeed.unreadCount(items, filter: filter)
            MenuBarPanel(
                unreadCount: unread,
                filter: $filter,
                canMarkAllRead: unread > 0,
                errorMessage: errorMessage,
                status: nil,
                onMarkAllRead: {},
                onRefresh: nil,
                actions: .inert,
                content: {
                    MenuBarFeedList(
                        latest: Self.rows(items, filter: filter),
                        current: items,
                        filter: filter,
                        onOpen: { _ in },
                        onOpenApp: {}
                    )
                }
            )
        }
    }

    extension SampleWorkspace {
        /// The sample rows, all read: the popover is caught up.
        static var allReadItems: [InboxItem] {
            items.map { item in
                var item = item
                item.readAt = item.readAt ?? item.createdAt
                return item
            }
        }
    }

    #Preview("Menu bar popover, Light") {
        MenuBarPanelSample(errorMessage: "Linear couldn't be reached.")
            .environment(\.colorScheme, .light)
    }

    #Preview("Menu bar popover, Dark") {
        MenuBarPanelSample(errorMessage: "Linear couldn't be reached.")
            .environment(\.colorScheme, .dark)
    }

    #Preview("Menu bar popover, caught up") {
        MenuBarPanelSample(items: SampleWorkspace.allReadItems)
    }
#endif
