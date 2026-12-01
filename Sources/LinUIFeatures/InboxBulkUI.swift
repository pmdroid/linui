import LinUICore
import SwiftUI

/// Two or more selected Linear rows, which the bulk actions act on together.
struct InboxBulkSelection {
    var items: [InboxItem]

    /// Nil unless more than one row is selected.
    init?(_ items: [InboxItem]) {
        guard items.count > 1 else {
            return nil
        }
        self.items = items
    }

    var ids: [InboxItem.ID] {
        items.map(\.id)
    }

    var hasUnread: Bool {
        items.contains(where: \.isUnread)
    }

    var hasRead: Bool {
        items.contains { !$0.isUnread }
    }
}

/// Mark as read, Mark as unread and Archive for a multi-selection. There is
/// no Delete: Linear's API has no mutation that deletes a notification.
struct InboxBulkButtons: View {
    var bulk: InboxBulkSelection
    var handlers: InboxActionHandlers
    var iconsOnly = false

    var body: some View {
        Button {
            handlers.setRead(bulk.ids, true)
        } label: {
            Label("Mark as Read", systemImage: "envelope.open")
        }
        .help(bulk.hasUnread ? "Mark the selected notifications as read (⇧⌘U)" : "Mark as read")
        .disabled(!bulk.hasUnread)

        Button {
            handlers.setRead(bulk.ids, false)
        } label: {
            Label("Mark as Unread", systemImage: "envelope.badge")
        }
        .help(bulk.hasUnread ? "Mark as unread" : "Mark the selected notifications as unread (⇧⌘U)")
        .disabled(!bulk.hasRead)

        Button {
            handlers.archiveSelection(bulk.ids)
        } label: {
            Label("Archive", systemImage: "archivebox")
        }
        .help("Archive the selected notifications (⌘⌫)")
    }
}

/// The bar above the list while more than one row is selected.
struct InboxBulkBar: View {
    var bulk: InboxBulkSelection
    var handlers: InboxActionHandlers
    var onClear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("\(bulk.items.count) selected")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
            Spacer(minLength: 8)
            InboxBulkButtons(bulk: bulk, handlers: handlers)
                .labelStyle(.titleAndIcon)
            Button(action: onClear) {
                Label("Clear Selection", systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Clear the selection")
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(LinUITheme.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(bulk.items.count) notifications selected")
    }
}

/// Right-click menu for a multi-selection.
struct InboxBulkMenu: View {
    var bulk: InboxBulkSelection
    var handlers: InboxActionHandlers

    var body: some View {
        Button("Mark \(bulk.items.count) as Read") {
            handlers.setRead(bulk.ids, true)
        }
        .disabled(!bulk.hasUnread)
        Button("Mark \(bulk.items.count) as Unread") {
            handlers.setRead(bulk.ids, false)
        }
        .disabled(!bulk.hasRead)
        Divider()
        Button("Archive \(bulk.items.count) Notifications") {
            handlers.archiveSelection(bulk.ids)
        }
    }
}

/// "Mark all as read" for the inbox on screen.
struct MarkAllReadButton: View {
    /// Unread rows the button would mark. None disables it.
    var unread: Int
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Mark All as Read", systemImage: "checkmark.circle")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help(unread < 1 ? "Nothing unread to mark as read" : "Mark all as read (\(unread) unread)")
        .accessibilityLabel("Mark all as read")
        .disabled(unread < 1)
    }
}
