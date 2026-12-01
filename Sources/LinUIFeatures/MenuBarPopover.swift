// The menu bar extra is macOS-only; iOS has no menu bar.
#if os(macOS)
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

        public init(
            openItem: @escaping @MainActor (InboxItem.ID) -> Void,
            openApp: @escaping @MainActor () -> Void,
            openSettings: @escaping @MainActor () -> Void,
            quit: @escaping @MainActor () -> Void
        ) {
            self.openItem = openItem
            self.openApp = openApp
            self.openSettings = openSettings
            self.quit = quit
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

    /// The menu bar popover: the newest notifications with an All / Mentions /
    /// Reviews filter, Mark all read, and Open LinUI (⌘O). Clicking a row opens
    /// the main window on it.
    public struct MenuBarPopover: View {
        private let inbox: AppInbox
        private let actions: MenuBarActions
        @AppStorage("menuBar.filter") private var filter = MenuBarFilter.all

        public init(inbox: AppInbox, actions: MenuBarActions) {
            self.inbox = inbox
            self.actions = actions
        }

        public var body: some View {
            VStack(spacing: 0) {
                header
                Divider().overlay(LinUITheme.hairline)
                content
                if let message = errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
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
            .preferredColorScheme(.dark)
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
        /// and in the window at the same moment. Rows the inbox rules mute are
        /// left out, like in the sidebar.
        private var items: [InboxItem] {
            inbox.controller?.visibleItems ?? []
        }

        private var unreadInFilter: Int {
            MenuBarFeed.unreadCount(items, filter: filter)
        }

        private var unreadSummary: String {
            unreadInFilter == 1 ? "1 unread" : "\(unreadInFilter) unread"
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

        private var errorMessage: String? {
            if let failure = inbox.controller?.lastFailure {
                return failure.message
            }
            if case let .failed(message, _)? = inbox.sync?.status.phase {
                return message
            }
            return nil
        }

        private var header: some View {
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Inbox")
                        .font(.headline)
                    Text(unreadSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Button("Mark all read") {
                        markAllRead()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .disabled(unreadInFilter == 0 || inbox.controller == nil)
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
                if inbox.controller == nil {
                    placeholder {
                        ProgressView()
                            .controlSize(.small)
                    }
                } else if latest.isEmpty {
                    placeholder {
                        emptyState(emptyTitle, symbol: "checkmark.circle", detail: nil)
                    }
                } else {
                    // At most `MenuBarFeed.defaultLimit` rows, so no scroll view.
                    VStack(spacing: 0) {
                        ForEach(latest) { item in
                            MenuBarRow(item: item, projectColor: projectColor(for: item)) {
                                actions.openItem(item.id)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }

        private var emptyTitle: String {
            switch filter {
            case .all:
                "Nothing in your inbox"
            case .mentions:
                "No mentions"
            case .reviews:
                "No review requests"
            }
        }

        private var footer: some View {
            HStack(spacing: 8) {
                if let status = inbox.sync?.status {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(status.label(now: context.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                Spacer()
                Menu {
                    Button("Refresh Inbox") {
                        inbox.sync?.refreshNow()
                    }
                    .disabled(inbox.sync == nil)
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
                            .foregroundStyle(.secondary)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                .help("Open the LinUI window")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }

        private func placeholder(@ViewBuilder _ content: () -> some View) -> some View {
            content()
                .frame(maxWidth: .infinity, minHeight: 160)
        }

        private func emptyState(_ title: String, symbol: String, detail: String?) -> some View {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.subheadline.weight(.medium))
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        private func markAllRead() {
            guard let controller = inbox.controller else {
                return
            }
            _ = controller.markRead(ids: MenuBarFeed.unreadIDs(controller.visibleItems, filter: filter))
        }

        /// Linear's project color, as the sidebar's project dot uses it.
        private func projectColor(for item: InboxItem) -> Color {
            ProjectGlyph.normalizedHex(item.projectColor).flatMap { Color(hex: $0) } ?? .gray
        }
    }

    /// One notification in the popover. The whole row is the button.
    struct MenuBarRow: View {
        var item: InboxItem
        var projectColor: Color
        var onOpen: @MainActor () -> Void
        @State private var isHovered = false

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
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(RelativeTime.string(from: item.createdAt))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 6) {
                            if let identifier = item.issueIdentifier {
                                Text(identifier)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LinUITheme.accent)
                            }
                            Text(item.title)
                                .font(.subheadline)
                                .foregroundStyle(item.isUnread ? Color.primary : Color.secondary)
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
                        .fill(isHovered ? Color.white.opacity(0.06) : Color.clear)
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

        private var accessibilityText: String {
            var parts = [item.isUnread ? "Unread" : "Read", "\(item.actor.displayName) \(item.eventLabel)"]
            if let identifier = item.issueIdentifier {
                parts.append(identifier)
            }
            parts.append(item.title)
            if let project = item.projectName, !project.isEmpty {
                parts.append("in \(project)")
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
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.07)))
        }
    }

    #Preview("Menu bar rows") {
        VStack(spacing: 0) {
            ForEach(MenuBarFeed.latest(SampleWorkspace.items, filter: .all)) { item in
                MenuBarRow(item: item, projectColor: .gray) {}
            }
        }
        .frame(width: 380)
        .background(LinUITheme.list)
        .preferredColorScheme(.dark)
    }
#endif
