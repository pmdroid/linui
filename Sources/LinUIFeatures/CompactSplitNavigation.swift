import LinUICore
import SwiftUI

/// iPhone and narrow iPad windows collapse the inbox's `NavigationSplitView`
/// into a stack. `preferredCompactColumn` picks the screen on top; these
/// helpers move it when the user picks something.
extension Binding {
    /// Picking a value, even the one already selected, shows `column` in a
    /// collapsed split view. In columns it changes nothing.
    func showing(
        _ column: NavigationSplitViewColumn,
        in compactColumn: Binding<NavigationSplitViewColumn>
    ) -> Binding<Value> {
        Binding(
            get: { wrappedValue },
            set: { (newValue: Value) in
                wrappedValue = newValue
                compactColumn.wrappedValue = column
            }
        )
    }

    /// Picking a row shows `column`. Going back in the stack clears the
    /// selection, which leaves the column alone, so the same row can be
    /// opened again.
    func showingSelection<Wrapped>(
        _ column: NavigationSplitViewColumn,
        in compactColumn: Binding<NavigationSplitViewColumn>
    ) -> Binding<Value> where Value == Wrapped? {
        Binding(
            get: { wrappedValue },
            set: { (newValue: Wrapped?) in
                wrappedValue = newValue
                if newValue != nil {
                    compactColumn.wrappedValue = column
                }
            }
        )
    }
}

/// Keeps the inbox selection sensible as the split view collapses and
/// expands. A stack opens on the list with no row selected. When archiving
/// or snoozing the open row leaves no row to show, the stack goes back to
/// the list. Widening back to columns (iPad rotation, multitasking) selects
/// the first row again.
struct CompactSplitTracking: ViewModifier {
    @Binding var itemID: InboxItem.ID?
    @Binding var compactColumn: NavigationSplitViewColumn
    /// The row columns open by default, or nil.
    var firstItem: @MainActor () -> InboxItem.ID?

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    func body(content: Content) -> some View {
        content
            .onAppear {
                if isCompact {
                    // A preselected row would be highlighted without being open.
                    itemID = nil
                }
            }
            .onChange(of: itemID) { (_: InboxItem.ID?, newID: InboxItem.ID?) in
                if isCompact, newID == nil, compactColumn == .detail {
                    compactColumn = .content
                }
            }
        #if os(iOS)
            .onChange(of: horizontalSizeClass) { (_: UserInterfaceSizeClass?, _: UserInterfaceSizeClass?) in
                if !isCompact, itemID == nil {
                    itemID = firstItem()
                }
            }
        #endif
    }

    private var isCompact: Bool {
        #if os(iOS)
            horizontalSizeClass == .compact
        #else
            false
        #endif
    }
}
