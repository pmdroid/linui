import LinUICore
import SwiftUI

/// What the toolbar, row context menu, and Notification menu can do to a row.
struct InboxActionHandlers {
    var toggleRead: @MainActor (InboxItem.ID) -> Void
    var snooze: @MainActor (InboxItem.ID, SnoozePreset) -> Void
    var snoozeCustom: @MainActor (InboxItem.ID) -> Void
    var archive: @MainActor (InboxItem.ID) -> Void
    var archiveAllForIssue: @MainActor (InboxItem.ID) -> Void
    /// Marks several selected rows read (`true`) or unread in one change.
    var setRead: @MainActor ([InboxItem.ID], Bool) -> Void
    /// Archives several selected rows with one undo.
    var archiveSelection: @MainActor ([InboxItem.ID]) -> Void
}

/// The focused window's selection and actions, read by `InboxActionCommands`.
struct InboxFocusedActions {
    /// The open row.
    var selection: InboxItem?
    /// Every selected row, in list order. More than one makes the menu act on all of them.
    var selectedItems: [InboxItem] = []
    var handlers: InboxActionHandlers
    var canUndoArchive: Bool
    var undoArchive: @MainActor () -> Void
}

struct InboxFocusedActionsKey: FocusedValueKey {
    typealias Value = InboxFocusedActions
}

extension FocusedValues {
    var inboxActions: InboxFocusedActions? {
        get { self[InboxFocusedActionsKey.self] }
        set { self[InboxFocusedActionsKey.self] = newValue }
    }
}

enum InboxShortcut {
    static var toggleRead: KeyboardShortcut {
        KeyboardShortcut("u", modifiers: [.command, .shift])
    }

    static var archive: KeyboardShortcut {
        KeyboardShortcut(.delete, modifiers: [.command])
    }

    static var archiveAllForIssue: KeyboardShortcut {
        KeyboardShortcut(.delete, modifiers: [.command, .shift])
    }

    static var snoozeCustom: KeyboardShortcut {
        KeyboardShortcut("s", modifiers: [.command, .control])
    }

    static var undoArchive: KeyboardShortcut {
        KeyboardShortcut("z", modifiers: [.command, .control])
    }

    static func snooze(_ preset: SnoozePreset) -> KeyboardShortcut {
        switch preset {
        case .oneHour:
            KeyboardShortcut("1", modifiers: [.command, .control])
        case .tomorrow:
            KeyboardShortcut("2", modifiers: [.command, .control])
        case .nextWeek:
            KeyboardShortcut("3", modifiers: [.command, .control])
        }
    }
}

/// The Notification menu. Its shortcuts act on the selected row of the focused window.
public struct InboxActionCommands: Commands {
    @FocusedValue(\.inboxActions) private var actions: InboxFocusedActions?

    public init() {}

    public var body: some Commands {
        CommandMenu("Notification") {
            readButtons

            Menu("Snooze") {
                ForEach(SnoozePreset.allCases) { preset in
                    Button(preset.title) {
                        perform { $0.handlers.snooze($1.id, preset) }
                    }
                    .keyboardShortcut(InboxShortcut.snooze(preset))
                }
                Button("Custom…") {
                    perform { $0.handlers.snoozeCustom($1.id) }
                }
                .keyboardShortcut(InboxShortcut.snoozeCustom)
            }
            .disabled(actions?.selection == nil || bulk != nil)

            Divider()

            Button(archiveTitle) {
                if let actions, let bulk {
                    actions.handlers.archiveSelection(bulk.ids)
                } else {
                    perform { $0.handlers.archive($1.id) }
                }
            }
            .keyboardShortcut(InboxShortcut.archive)
            .disabled(actions?.selection == nil && bulk == nil)

            Button("Archive All for Issue") {
                perform { $0.handlers.archiveAllForIssue($1.id) }
            }
            .keyboardShortcut(InboxShortcut.archiveAllForIssue)
            .disabled(actions?.selection?.issueID == nil || bulk != nil)

            Button("Undo Archive") {
                actions?.undoArchive()
            }
            .keyboardShortcut(InboxShortcut.undoArchive)
            .disabled(actions?.canUndoArchive != true)
        }
    }

    private var archiveTitle: String {
        guard let bulk else {
            return "Archive"
        }
        return "Archive \(bulk.items.count) Notifications"
    }

    /// The selection when more than one row is selected.
    private var bulk: InboxBulkSelection? {
        InboxBulkSelection(actions?.selectedItems ?? [])
    }

    /// ⇧⌘U toggles the open row. With several rows it marks them all read
    /// while any is unread, else all unread; the other direction is listed too.
    @ViewBuilder
    private var readButtons: some View {
        if let actions, let bulk {
            Button("Mark \(bulk.items.count) as Read") {
                actions.handlers.setRead(bulk.ids, true)
            }
            .keyboardShortcut(bulk.hasUnread ? InboxShortcut.toggleRead : nil)
            .disabled(!bulk.hasUnread)
            Button("Mark \(bulk.items.count) as Unread") {
                actions.handlers.setRead(bulk.ids, false)
            }
            .keyboardShortcut(bulk.hasUnread ? nil : InboxShortcut.toggleRead)
            .disabled(!bulk.hasRead)
        } else {
            Button(actions?.selection?.isUnread == false ? "Mark as Unread" : "Mark as Read") {
                perform { $0.handlers.toggleRead($1.id) }
            }
            .keyboardShortcut(InboxShortcut.toggleRead)
            .disabled(actions?.selection == nil)
        }
    }

    @MainActor
    private func perform(_ action: @MainActor (InboxFocusedActions, InboxItem) -> Void) {
        guard let actions, let selection = actions.selection else {
            return
        }
        action(actions, selection)
    }
}

/// Row context menu: the same actions as the toolbar, for the clicked row.
struct InboxRowMenu: View {
    var item: InboxItem
    var handlers: InboxActionHandlers

    var body: some View {
        Button(item.isUnread ? "Mark as Read" : "Mark as Unread") {
            handlers.toggleRead(item.id)
        }
        Menu("Snooze") {
            ForEach(SnoozePreset.allCases) { preset in
                Button(preset.title) {
                    handlers.snooze(item.id, preset)
                }
            }
            Button("Custom…") {
                handlers.snoozeCustom(item.id)
            }
        }
        Divider()
        Button("Archive") {
            handlers.archive(item.id)
        }
        if item.issueID != nil {
            Button("Archive All for \(item.issueIdentifier ?? "Issue")") {
                handlers.archiveAllForIssue(item.id)
            }
        }
    }
}

/// Toolbar buttons for the selected row.
struct InboxToolbarButtons: View {
    var selection: InboxItem?
    /// Every selected row. With more than one, read and archive act on all of them.
    var selectedItems: [InboxItem] = []
    var handlers: InboxActionHandlers

    var body: some View {
        if let bulk = InboxBulkSelection(selectedItems) {
            InboxBulkButtons(bulk: bulk, handlers: handlers)
        } else {
            singleRowButtons
        }
    }

    @ViewBuilder
    private var singleRowButtons: some View {
        Button {
            if let selection {
                handlers.toggleRead(selection.id)
            }
        } label: {
            if selection?.isUnread == false {
                Label("Mark as Unread", systemImage: "envelope.badge")
            } else {
                Label("Mark as Read", systemImage: "envelope.open")
            }
        }
        .help(selection?.isUnread == false ? "Mark as unread (⇧⌘U)" : "Mark as read (⇧⌘U)")
        .disabled(selection == nil)

        Menu {
            ForEach(SnoozePreset.allCases) { preset in
                Button(preset.title) {
                    if let selection {
                        handlers.snooze(selection.id, preset)
                    }
                }
            }
            Button("Custom…") {
                if let selection {
                    handlers.snoozeCustom(selection.id)
                }
            }
        } label: {
            Label("Snooze", systemImage: "clock")
        }
        .help("Snooze")
        .disabled(selection == nil)

        Menu {
            Button("Archive All for \(selection?.issueIdentifier ?? "Issue")") {
                if let selection {
                    handlers.archiveAllForIssue(selection.id)
                }
            }
            .disabled(selection?.issueID == nil)
        } label: {
            Label("Archive", systemImage: "archivebox")
        } primaryAction: {
            if let selection {
                handlers.archive(selection.id)
            }
        }
        .help("Archive (⌘⌫)")
        .disabled(selection == nil)
    }
}

/// Undo and error messages at the bottom of the window. They float over the
/// list rows, so they draw on an opaque theme surface (`LinUITheme.banner`)
/// that is light in Light mode and dark in Dark mode.
struct InboxBanners: View {
    var undo: ArchiveUndo?
    var failure: InboxActionFailure?
    var onUndo: () -> Void
    var onDismissFailure: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let failure {
                banner(
                    systemImage: "exclamationmark.triangle.fill",
                    tint: LinUITheme.warning,
                    message: failure.message
                ) {
                    Button("Dismiss", action: onDismissFailure)
                }
            }
            if let undo {
                banner(systemImage: "archivebox", tint: LinUITheme.secondaryText, message: undo.message) {
                    Button("Undo", action: onUndo)
                        .help("Undo archive (⌃⌘Z)")
                }
            }
        }
        .padding(16)
        .animation(.easeOut(duration: 0.2), value: undo?.id)
        .animation(.easeOut(duration: 0.2), value: failure?.id)
    }

    private func banner(
        systemImage: String,
        tint: Color,
        message: String,
        @ViewBuilder action: () -> some View
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            Text(message)
                .font(.callout)
                .lineLimit(2)
            Spacer(minLength: 8)
            action()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 520)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.banner))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(LinUITheme.hairline, lineWidth: 1)
        }
        .shadow(radius: 8, y: 2)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}

/// A pending custom snooze, shown as a sheet.
struct CustomSnoozeRequest: Identifiable {
    var id: InboxItem.ID
    var title: String
}

struct CustomSnoozeSheet: View {
    var request: CustomSnoozeRequest
    var onSnooze: (Date) -> Void
    var onCancel: () -> Void

    @State private var date = SnoozePreset.defaultCustomDate(from: Date())

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Snooze until")
                .font(.headline)
            Text(request.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            DatePicker(
                "Date and time",
                selection: $date,
                in: Date()...,
                displayedComponents: [.date, .hourAndMinute]
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Snooze") {
                    onSnooze(date)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(SnoozePreset.validCustomDate(date, now: Date()) == nil)
            }
        }
        .padding(20)
        .frame(minWidth: 320)
    }
}
