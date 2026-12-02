import LinUIAgent
import LinUICore
import SwiftUI

/// The notification list for one bucket.
///
/// Keyboard: ↑/↓ move the selection (the List handles them while it has focus,
/// and it takes focus when the window opens). Return or a double-click opens the
/// notification in Linear. Return is handled explicitly, because Apple documents
/// `primaryAction` only for double-click; `open` drops a repeat within half a
/// second in case both fire for one key press.
///
/// Selection: ⌘-click adds or drops a row, ⇧-click selects a range, and ⌘A
/// (Edit › Select All) selects every row listed, all through the `List`'s
/// own `Set` selection. The window opens the latest pick in the detail pane.
/// With more than one row selected a bar above the list, the context menu
/// and the Notification menu act on all of them.
struct InboxListView: View {
    var bucket: InboxBucket?
    var items: [InboxItem]
    @Binding var selection: Set<InboxItem.ID>
    /// The row the detail pane shows. Return opens it in Linear.
    var openID: InboxItem.ID?
    @Binding var filter: InboxFilter
    var handlers: InboxActionHandlers
    /// Unread rows "Mark all as read" would mark in this inbox.
    var markAllCount: Int
    var onMarkAllRead: () -> Void
    @Binding var grouping: InboxGrouping
    var sections: [InboxSection<InboxItem>]
    var presentation: InboxSectionPresentation

    @FocusState private var listFocused: Bool
    @State private var lastOpen: (id: InboxItem.ID, at: Date)?
    /// The row whose Snooze swipe action is asking for a time (iOS).
    @State private var snoozeTarget: InboxItem?
    @Environment(\.openURL) private var openURL
    /// Guide lines and review suggestion icons for pull request rows. Absent
    /// in the sample workspace and previews; empty while the agent is off.
    @Environment(GuideSummaryCoordinator.self) private var guides: GuideSummaryCoordinator?
    /// Export Debug Data… and Copy Debug Data. Set by the macOS app only.
    @Environment(\.debugExport) private var debugExport

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(LinUITheme.hairline)
            if let bulk = InboxBulkSelection(selectedItems) {
                InboxBulkBar(bulk: bulk, handlers: handlers) {
                    selection = openID.map { Set([$0]) } ?? []
                }
                Divider().overlay(LinUITheme.hairline)
            }
            if items.isEmpty {
                ContentUnavailableView(
                    filter == .unread ? "All caught up" : "Nothing in this inbox",
                    systemImage: "checkmark.circle",
                    description: Text(
                        filter == .unread
                            ? "No unread notifications here. Switch to All to see read ones."
                            : "This inbox has no notifications."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                rowMenu(list)
                    .onKeyPress(.return) {
                        guard selection.count == 1, let openID, url(for: [openID]) != nil else {
                            return .ignored
                        }
                        open([openID])
                        return .handled
                    }
                    .confirmationDialog(
                        "Snooze",
                        isPresented: snoozeDialogShown,
                        titleVisibility: .visible,
                        presenting: snoozeTarget
                    ) { (item: InboxItem) in
                        SnoozeChoices(item: item, handlers: handlers)
                    }
            }
        }
        .background(LinUITheme.list)
        .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 460)
        .compactNavigationTitle(bucket?.name ?? "Inbox")
    }

    private var list: some View {
        List(selection: $selection) {
            if grouping == .none {
                ForEach(items, content: listRow)
            } else {
                ForEach(sections) { section in
                    let expanded = presentation.expansion(section.id)
                    Section {
                        if expanded.wrappedValue {
                            ForEach(section.rows, content: listRow)
                        }
                    } header: {
                        let unread = section.rows.filter(\.isUnread).map(\.id)
                        presentation.header(section, markRead: unread.isEmpty ? nil : {
                            handlers.setRead(unread, true)
                        })
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .focused($listFocused)
        .defaultFocus($listFocused, true)
    }

    private func listRow(_ item: InboxItem) -> some View {
        row(item)
            .tag(item.id)
            .inboxSwipeActions(for: item, handlers: handlers) {
                snoozeTarget = item
            }
    }

    /// The row, with its pull request's Guide line and the agent's
    /// suggestion under it when there are any.
    private func row(_ item: InboxItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            InboxRow(
                item: item,
                suggestion: guides?.badge(for: item.id),
                isSilenced: bucket?.isSilenced(item.id) ?? false
            )
            if let line = guides?.summary(for: item.id) {
                GuideSummaryLine(text: line)
                    .padding(.leading, 55)
            }
        }
    }

    /// Right-click (Mac) or long-press (iOS) menu. Double-click or Return
    /// opens the row in Linear on the Mac. iOS gets no primary action,
    /// because it would replace the tap that opens the row.
    private func rowMenu(_ list: some View) -> some View {
        #if os(macOS)
            list.contextMenu(forSelectionType: InboxItem.ID.self) { ids in
                menu(for: ids)
            } primaryAction: { ids in
                open(ids)
            }
        #else
            list.contextMenu(forSelectionType: InboxItem.ID.self) { ids in
                menu(for: ids)
            }
        #endif
    }

    @ViewBuilder
    private func menu(for ids: Set<InboxItem.ID>) -> some View {
        Button("Open in Linear") {
            open(ids)
        }
        .disabled(url(for: ids) == nil)
        if let bulk = InboxBulkSelection(items.filter { ids.contains($0.id) }) {
            Divider()
            InboxBulkMenu(bulk: bulk, handlers: handlers)
        } else if let item = item(for: ids) {
            Divider()
            InboxRowMenu(item: item, handlers: handlers)
        }
        if let debugExport {
            Divider()
            DebugExportMenuItems(actions: debugExport, ids: items.filter { ids.contains($0.id) }.map(\.id))
        }
    }

    private var snoozeDialogShown: Binding<Bool> {
        Binding(
            get: { snoozeTarget != nil },
            set: { (shown: Bool) in
                if !shown {
                    snoozeTarget = nil
                }
            }
        )
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bucket?.name ?? "Inbox")
                    .font(.headline)
                Text("\(bucket?.unreadCount ?? 0) unread")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            MarkAllReadButton(unread: markAllCount, action: onMarkAllRead)
            InboxFilterPicker(filter: $filter)
            InboxGroupingPicker(grouping: $grouping)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// The selected rows in list order.
    private var selectedItems: [InboxItem] {
        items.filter { selection.contains($0.id) }
    }

    /// The row a single-row context menu acts on.
    private func item(for ids: Set<InboxItem.ID>) -> InboxItem? {
        guard let id = ids.first, ids.count == 1 else {
            return nil
        }
        return items.first { $0.id == id }
    }

    private func url(for ids: Set<InboxItem.ID>) -> URL? {
        guard let id = ids.first, ids.count == 1 else {
            return nil
        }
        return items.first { $0.id == id }?.url
    }

    private func open(_ ids: Set<InboxItem.ID>) {
        guard let id = ids.first, let url = url(for: ids) else {
            return
        }
        let now = Date()
        if let lastOpen, lastOpen.id == id, now.timeIntervalSince(lastOpen.at) < 0.5 {
            return
        }
        lastOpen = (id, now)
        openURL(url)
    }
}

/// One notification: unread dot, actor avatar with the type icon, issue
/// identifier and title, the one-line summary and snippet, and relative time.
/// A pull request row with a cached review suggestion for its current head
/// also shows the verdict's icon, with the rationale as its tooltip.
struct InboxRow: View {
    var item: InboxItem
    var suggestion: ReviewSuggestionBadge?
    /// In a muted project: listed, but not counted. The unread dot turns
    /// grey and a bell-slash follows the time.
    var isSilenced = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(item.isUnread ? (isSilenced ? Color.secondary : LinUITheme.unread) : Color.clear)
                .frame(width: 7, height: 7)
                .padding(.top, 6)
            AvatarView(person: item.actor, size: 28)
                .overlay(alignment: .bottomTrailing) {
                    NotificationKindIcon(kind: item.kind, size: 15)
                        .offset(x: 4, y: 4)
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let identifier = item.issueIdentifier {
                        Text(identifier)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LinUITheme.accent)
                            .fixedSize()
                    }
                    Text(item.title)
                        .font(.subheadline.weight(item.isUnread ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(RelativeTime.string(from: item.createdAt))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    if isSilenced {
                        Image(systemName: "bell.slash")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("This project is muted: it doesn't count as unread or alert.")
                    }
                    if let suggestion {
                        ReviewVerdictIcon(badge: suggestion)
                    }
                }
                HStack(spacing: 6) {
                    Text(item.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if showsMissingData, item.diagnosis.hasMissingData {
                        MissingDataBadge(diagnosis: item.diagnosis)
                    }
                }
                if !item.snippet.isEmpty {
                    Text(item.snippet)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        let read = item.isUnread ? "Unread" : "Read"
        return isSilenced ? "\(read), muted" : read
    }

    /// Settings › Developer: badge the row when its data is missing.
    @AppStorage(DebugPreferences.developerModeKey)
    private var showsMissingData = DebugPreferences.developerModeDefault
}
