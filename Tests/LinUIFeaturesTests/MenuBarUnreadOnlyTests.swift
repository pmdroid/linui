import AppKit
import Foundation
@testable import LinUICore
@testable import LinUIFeatures
import SwiftUI
import Testing

/// The menu bar popover lists only unread notifications, and says "All
/// caught up" with Open LinUI when none are left (PAS-3083). Each render is
/// saved as a PNG with the other snapshots (`LINUI_SNAPSHOT_DIR`).
@MainActor
struct MenuBarUnreadOnlyTests {
    /// The sample inbox has read rows, so it shows they are left out.
    @Test func theSampleListsOnlyUnreadRows() throws {
        let items = SampleWorkspace.items
        try #require(items.contains { !$0.isUnread })
        for filter in MenuBarFilter.allCases {
            let rows = MenuBarPanelSample.rows(items, filter: filter)
            #expect(rows.allSatisfy { $0.isUnread })
            #expect(rows.count == min(
                MenuBarFeed.unreadCount(items, filter: filter),
                MenuBarFeed.defaultLimit
            ))
        }
        #expect(MenuBarPanelSample.rows(SampleWorkspace.allReadItems, filter: .all).isEmpty)
    }

    @Test(arguments: ThemeAppearance.allCases)
    func unreadOnlyListSnapshot(appearance: ThemeAppearance) throws {
        let palette = ThemePalette.palette(for: appearance)
        let image = try Snapshot.render(
            MenuBarPanelSample(),
            appearance: appearance,
            name: "menu-bar-popover-unread-only-\(appearance)"
        )
        #expect(Resolve.matches(image.color(atPoint: CGPoint(x: 3, y: 3)), palette.list))
    }

    @Test(arguments: ThemeAppearance.allCases)
    func caughtUpSnapshot(appearance: ThemeAppearance) throws {
        let palette = ThemePalette.palette(for: appearance)
        let caughtUp = try Snapshot.render(
            MenuBarPanelSample(items: SampleWorkspace.allReadItems),
            appearance: appearance,
            name: "menu-bar-popover-caught-up-\(appearance)"
        )
        #expect(Resolve.matches(caughtUp.color(atPoint: CGPoint(x: 3, y: 3)), palette.list))
        // Not a list of read rows: the empty state is shorter than the
        // sample's unread rows.
        let listed = try Snapshot.render(
            MenuBarPanelSample(),
            appearance: appearance,
            name: "menu-bar-popover-listed-\(appearance)"
        )
        #expect(caughtUp.rep.pixelsHigh < listed.rep.pixelsHigh)
    }

    @Test(arguments: ThemeAppearance.allCases)
    func caughtUpStateSnapshot(appearance: ThemeAppearance) throws {
        let view = MenuBarCaughtUp(filter: .mentions, onOpenApp: {})
            .frame(width: 380)
            .background(LinUITheme.list)
        let image = try Snapshot.render(
            view,
            appearance: appearance,
            name: "menu-bar-caught-up-\(appearance)"
        )
        #expect(image.rep.pixelsHigh > 0)
    }
}
