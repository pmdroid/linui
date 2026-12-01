import LinUICore
import SwiftUI

extension View {
    /// iPhone and iPad: swipe right to mark a row read or unread, swipe left
    /// to archive it (a full swipe archives) or to pick a snooze time. The
    /// Mac uses the toolbar, the row menu and keyboard shortcuts instead.
    func inboxSwipeActions(
        for item: InboxItem,
        handlers: InboxActionHandlers,
        snooze: @escaping @MainActor () -> Void
    ) -> some View {
        #if os(iOS)
            swipeActions(edge: .leading) {
                Button {
                    handlers.toggleRead(item.id)
                } label: {
                    if item.isUnread {
                        Label("Read", systemImage: "envelope.open")
                    } else {
                        Label("Unread", systemImage: "envelope.badge")
                    }
                }
                .tint(LinUITheme.unread)
            }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                    handlers.archive(item.id)
                } label: {
                    Label("Archive", systemImage: "archivebox")
                }
                Button {
                    snooze()
                } label: {
                    Label("Snooze", systemImage: "clock")
                }
                .tint(.orange)
            }
        #else
            self
        #endif
    }
}

/// The snooze choices for a swiped row, shown as a confirmation dialog.
struct SnoozeChoices: View {
    var item: InboxItem
    var handlers: InboxActionHandlers

    var body: some View {
        ForEach(SnoozePreset.allCases) { preset in
            Button(preset.title) {
                handlers.snooze(item.id, preset)
            }
        }
        Button("Custom…") {
            handlers.snoozeCustom(item.id)
        }
    }
}
