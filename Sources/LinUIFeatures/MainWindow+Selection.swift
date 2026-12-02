import LinUICore
import SwiftUI

/// Multi-select and "Mark all as read" in the main window.
///
/// `itemID` stays the open row, which the detail pane
/// and auto-mark-read follow. `picks` adds the other selected rows. Code that
/// opens a row directly (a deep link, the next row after an archive) sets
/// only `itemID`, which selects that row alone.
extension MainWindow {
    /// The rows the list shows selected.
    var selectedIDs: Set<InboxItem.ID> {
        let ids = picks.ids(open: itemID)
        if grouping == .none, bucketID != .muted || filters[.muted] == .all {
            return ids
        }
        return ids.intersection(listOrder)
    }

    /// The list's rows top to bottom: what a range and ⌘A cover.
    var listOrder: [InboxItem.ID] {
        if bucketID == .muted {
            if grouping == .none {
                return visibleMutedEntries.map(\.id)
            }
            return mutedSections.filter { isSectionExpanded($0.id) }.flatMap(\.rows).map(\.id)
        }
        return listedItems(in: bucketID).map(\.id)
    }

    /// The list's selection. A change opens the latest picked row. In a
    /// collapsed split view, picking one row shows it.
    var selectionBinding: Binding<Set<InboxItem.ID>> {
        Binding(
            get: { selectedIDs },
            set: { (newIDs: Set<InboxItem.ID>) in
                var next: InboxMultiSelection = picks
                let open: InboxItem.ID? = next.update(to: newIDs, open: itemID, order: listOrder)
                picks = next
                itemID = open
                if open != nil, newIDs.count == 1 {
                    compactColumn = .detail
                }
            }
        )
    }

    /// The selected Linear rows in list order. Muted review rows are left
    /// out: bulk actions only apply to Linear notifications.
    var selectedItems: [InboxItem] {
        let visible = selectedIDs
        return picks.ordered(in: listOrder, open: itemID).compactMap { (id: InboxItem.ID) in
            visible.contains(id) ? controller.item(id: id) : nil
        }
    }

    /// Archives the selected rows with one undo and opens the next row.
    func archiveSelection(_ ids: [InboxItem.ID]) {
        moveSelection(awayFrom: Set(ids))
        _ = controller.archive(ids: ids)
    }

    /// The unread rows of the inbox on screen. Muted rows are only in Muted,
    /// so All and the project inboxes never mark them.
    var markAllReadTargets: [InboxItem.ID] {
        InboxMarkAll.targets(in: controller.outline, bucket: bucketID, filter: filters[bucketID])
    }

    func markAllRead() {
        _ = controller.markAllRead(in: bucketID, filter: filters[bucketID])
    }
}
