import SwiftUI

/// Lets menu commands reach the inbox of the focused window.
public struct InboxSyncFocusedKey: FocusedValueKey {
    public typealias Value = InboxSync
}

public extension FocusedValues {
    var inboxSync: InboxSync? {
        get { self[InboxSyncFocusedKey.self] }
        set { self[InboxSyncFocusedKey.self] = newValue }
    }
}

/// View → Refresh Inbox (⌘R). Disabled until an inbox window is focused.
public struct InboxCommands: Commands {
    @FocusedValue(\.inboxSync) private var sync

    public init() {}

    public var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Refresh Inbox") {
                sync?.refreshNow()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(sync == nil)
        }
    }
}
