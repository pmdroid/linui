import LinUICore
import SwiftUI

/// What the Muted list and detail can do with a row.
struct MutedActions {
    /// Shows the row in its inbox again and leaves the rule on for others.
    var showAnyway: @MainActor (MutedEntry.ID) -> Void
    /// Turns off the rule that hides the row, which brings back every row it hid.
    var turnOffRule: @MainActor (InboxRule.ID) -> Void
    var editRule: @MainActor (InboxRule.ID) -> Void
    /// Read, snooze and archive for Linear rows.
    var inbox: InboxActionHandlers
    /// False when the window has no rules to change (previews).
    var canChangeRules: Bool
}

/// The Muted bucket: rows a mute rule hides, grouped by rule or in one list.
///
/// Keyboard: ↑/↓ move the selection, as in the other lists. With nothing
/// muted, Return opens Settings › Filters, and the sidebar keeps its focus.
///
/// Rows multi-select like the inbox list. With two or more Linear rows
/// selected, read, unread and archive act on all of them; review rows are
/// left out of bulk actions.
struct MutedListView: View {
    var muted: MutedInbox
    @Binding var mode: MutedListMode
    @Binding var selection: Set<MutedEntry.ID>
    /// The row the detail pane shows.
    var openID: MutedEntry.ID?
    var actions: MutedActions
    @Binding var grouping: InboxGrouping
    @Binding var filter: InboxFilter
    var sections: [InboxSection<MutedEntry>]
    var presentation: InboxSectionPresentation
    var onMarkRead: ([MutedEntry]) -> Void

    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(LinUITheme.hairline)
            if let bulk = InboxBulkSelection(notifications(in: selection)) {
                InboxBulkBar(bulk: bulk, handlers: actions.inbox) {
                    selection = openID.map { Set([$0]) } ?? []
                }
                Divider().overlay(LinUITheme.hairline)
            }
            if muted.isEmpty {
                emptyState
            } else if filter == .unread, !muted.entries.contains(where: \.isUnread) {
                ContentUnavailableView("All caught up", systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
        .background(LinUITheme.list)
        .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 460)
        .compactNavigationTitle("Muted")
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Muted")
                        .font(.headline)
                        .lineLimit(1)
                    Text(muted.count == 1 ? "1 item" : "\(muted.count) items")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if grouping == .none {
                    ruleModePicker
                }
                FilterSettingsButton(iconOnly: true)
                    .buttonStyle(.borderless)
            }
            HStack {
                Spacer()
                MarkAllReadButton(unread: muted.entries.filter(\.isUnread).count) {
                    onMarkRead(muted.entries)
                }
                InboxFilterPicker(filter: $filter)
                InboxGroupingPicker(grouping: $grouping)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var ruleModePicker: some View {
        Picker("Group", selection: $mode) {
            ForEach(MutedListMode.allCases) { (option: MutedListMode) in
                Text(option.title).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 140)
    }

    private func filtered(_ entries: [MutedEntry]) -> [MutedEntry] {
        entries.filter { filter == .all || $0.isUnread }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nothing muted", systemImage: "bell.slash")
        } description: {
            Text("Notifications and review requests that your mute rules hide are listed here, so "
                + "nothing gets lost. They don't count as unread and don't alert.")
        } actions: {
            FilterSettingsButton()
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List(selection: $selection) {
            if grouping != .none {
                ForEach(sections) { section in
                    Section {
                        if presentation.expansion(section.id).wrappedValue {
                            ForEach(section.rows, content: row)
                        }
                    } header: {
                        let unread = section.rows.filter(\.isUnread)
                        presentation.header(section, markRead: unread.isEmpty ? nil : { onMarkRead(unread) })
                    }
                }
            } else if mode == .byRule {
                ForEach(muted.groups) { (group: MutedGroup) in
                    let entries = filtered(group.entries)
                    if !entries.isEmpty {
                        Section {
                            ForEach(entries, content: row)
                        } header: {
                            groupHeader(group, count: entries.count)
                        }
                    }
                }
            } else {
                ForEach(filtered(muted.entries), content: row)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .focused($listFocused)
        .defaultFocus($listFocused, true)
        .contextMenu(forSelectionType: MutedEntry.ID.self) { (ids: Set<MutedEntry.ID>) in
            if let id = ids.first, ids.count == 1, let entry = muted.entry(id: id) {
                MutedRowMenu(entry: entry, actions: actions)
            } else if let bulk = InboxBulkSelection(notifications(in: ids)) {
                InboxBulkMenu(bulk: bulk, handlers: actions.inbox)
            }
        }
    }

    /// The selected Linear rows, in list order.
    private func notifications(in ids: Set<MutedEntry.ID>) -> [InboxItem] {
        muted.orderedEntries(mode).compactMap { (entry: MutedEntry) in
            ids.contains(entry.id) ? entry.notification : nil
        }
    }

    private func groupHeader(_ group: MutedGroup, count: Int) -> some View {
        HStack {
            Text(group.name)
                .lineLimit(1)
            Spacer()
            Text("\(count)")
                .monospacedDigit()
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func row(_ entry: MutedEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch entry.content {
            case let .notification(item):
                InboxRow(item: item)
            case let .review(row):
                ReviewRowView(row: row)
            }
            if entry.id == openID, selection.count <= 1, actions.canChangeRules {
                HStack(spacing: 8) {
                    Button {
                        actions.showAnyway(entry.id)
                    } label: {
                        Label("Show anyway", systemImage: "eye")
                    }
                    Button("Turn off rule") {
                        actions.turnOffRule(entry.ruleID)
                    }
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .padding(.leading, 55)
                .padding(.bottom, 4)
            }
        }
        .tag(entry.id)
    }
}

/// Right-click (Mac) or long-press (iOS) menu for a muted row.
struct MutedRowMenu: View {
    var entry: MutedEntry
    var actions: MutedActions

    var body: some View {
        Group {
            Button("Show Anyway") {
                actions.showAnyway(entry.id)
            }
            Button("Unmute and Turn Off Rule") {
                actions.turnOffRule(entry.ruleID)
            }
            Button("Edit Rule…") {
                actions.editRule(entry.ruleID)
            }
        }
        .disabled(!actions.canChangeRules)
        if let item = entry.notification {
            Divider()
            InboxRowMenu(item: item, handlers: actions.inbox)
        }
    }
}

/// The detail column for the Muted bucket: why the row is hidden, then the
/// full message and issue, or the pull request.
struct MutedDetailView: View {
    var entry: MutedEntry?
    var rule: InboxRule?
    var actions: MutedActions
    var issues: IssueDetailStore
    var replies: ReplyComposer

    var body: some View {
        if let entry {
            VStack(spacing: 0) {
                MutedRuleCard(entry: entry, rule: rule, actions: actions)
                    .padding(16)
                Divider().overlay(LinUITheme.hairline)
                switch entry.content {
                case let .notification(item):
                    IssueDetailView(item: item, store: issues, replies: replies)
                case let .review(row):
                    ReviewPaneView(row: row)
                }
            }
            .background(LinUITheme.detail)
        } else {
            ContentUnavailableView(
                "No muted item selected",
                systemImage: "bell.slash",
                description: Text("Choose a row to read it and see which rule hid it.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinUITheme.detail)
        }
    }
}

/// "Muted by rule": the rule, why it matched, and the ways to bring the row back.
struct MutedRuleCard: View {
    var entry: MutedEntry
    var rule: InboxRule?
    var actions: MutedActions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "bell.slash")
                    .foregroundStyle(.secondary)
                Text("Muted by rule")
                    .font(.headline)
                Text(rule.map { $0.name.isEmpty ? "Untitled rule" : $0.name } ?? "Removed rule")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if rule?.isBuiltIn == true {
                    Text("Built-in")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(LinUITheme.tagFill))
                }
            }
            if let rule {
                Text(rule.mutedExplanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
    }

    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                buttonRow
                Spacer(minLength: 8)
                note
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    buttonRow
                }
                note
            }
        }
    }

    private var buttonRow: some View {
        Group {
            Button {
                actions.showAnyway(entry.id)
            } label: {
                Label("Show anyway", systemImage: "eye")
            }
            Button("Unmute and turn off rule") {
                actions.turnOffRule(entry.ruleID)
            }
            .disabled(rule?.isEnabled != true)
            Button("Edit rule…") {
                actions.editRule(entry.ruleID)
            }
            .disabled(rule == nil)
        }
        .buttonStyle(.bordered)
        .disabled(!actions.canChangeRules)
    }

    private var note: some View {
        Text("Show anyway leaves the rule on")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// Opens Settings › Filters, where the rules are edited.
struct FilterSettingsButton: View {
    var title = "Edit Rules…"
    var iconOnly = false

    @AppStorage(SettingsView.Tab.storageKey) private var settingsTab = SettingsView.Tab.general
    @Environment(\.openLinUISettings) private var openLinUISettings
    #if os(macOS)
        @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        Button {
            settingsTab = .filters
            open()
        } label: {
            if iconOnly {
                Label(title, systemImage: "line.3.horizontal.decrease.circle")
                    .labelStyle(.iconOnly)
            } else {
                Text(title)
            }
        }
        .help("Open Settings › Filters")
        .accessibilityLabel("Edit inbox rules")
    }

    private func open() {
        #if os(macOS)
            openSettings()
        #else
            openLinUISettings?()
        #endif
    }
}
