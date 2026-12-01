import AppKit
import Foundation
import LinUIAgent
@testable import LinUICore
@testable import LinUIFeatures
import SwiftUI
import Testing

/// Settings › Agent in a window shorter than the tab (PAS-3081). The
/// Settings window used to grow to the selected tab's full height, which put
/// the bottom of this tab off a laptop display. Now the window keeps its
/// height and the tab's grouped form scrolls. Both renders are saved as PNGs
/// with the other snapshots (`LINUI_SNAPSHOT_DIR`): the top, with the
/// primary controls, and scrolled to the bottom.
@MainActor
struct AgentSettingsLayoutTests {
    private static let size = CGSize(width: 480, height: 560)

    private func makePreferences() throws -> (AgentPreferences, () -> Void) {
        let name = "AgentSettingsLayoutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let preferences = AgentPreferences(store: AgentSettingsStore(defaults: defaults))
        return (preferences, { defaults.removePersistentDomain(forName: name) })
    }

    /// What the old window shrink-wrapped to: taller than the small window,
    /// so without scrolling the bottom of the tab would be cut off.
    @Test
    func tabIsTallerThanASmallWindow() throws {
        let (preferences, cleanUp) = try makePreferences()
        defer { cleanUp() }
        let fullHeight = NSHostingView(rootView: AgentSettingsView(preferences: preferences)
            .frame(width: Self.size.width)
            .fixedSize(horizontal: false, vertical: true))
            .fittingSize.height
        #expect(fullHeight > Self.size.height, "full height \(fullHeight)")
    }

    @Test(arguments: [ThemeAppearance.light, .dark])
    func tabScrollsInASmallWindow(appearance: ThemeAppearance) throws {
        let (preferences, cleanUp) = try makePreferences()
        defer { cleanUp() }
        let view = AgentSettingsView(preferences: preferences)
            .frame(width: Self.size.width, height: Self.size.height)

        var atTop: Scrolled?
        let top = try Snapshot
            .render(view, appearance: appearance, name: "settings-agent-\(appearance)") { host in
                atTop = try scrolled(formScrollView(in: host))
            }
        #expect(top.rep.pixelsHigh == Int(Self.size.height * CGFloat(top.rep.pixelsWide) / Self.size.width))
        let start = try #require(atTop)
        #expect(start.documentHeight > start.visibleHeight, "nothing to scroll: \(start)")
        #expect(start.isAtTop, "should open at the top, with the enable toggle: \(start)")

        var atBottom: Scrolled?
        _ = try Snapshot
            .render(view, appearance: appearance, name: "settings-agent-\(appearance)-scrolled") { host in
                let scrollView = try formScrollView(in: host)
                scrollToBottom(scrollView)
                atBottom = scrolled(scrollView)
            }
        let end = try #require(atBottom)
        #expect(end.isAtBottom, "the last section should be reachable: \(end)")
    }

    // MARK: - Helpers

    /// Where a scroll view is scrolled to, in its document's coordinates.
    private struct Scrolled: CustomStringConvertible {
        var documentHeight: CGFloat
        var visible: CGRect
        var isFlipped: Bool

        var visibleHeight: CGFloat {
            visible.height
        }

        var isAtTop: Bool {
            isFlipped ? visible.minY <= 1 : visible.maxY >= documentHeight - 1
        }

        var isAtBottom: Bool {
            isFlipped ? visible.maxY >= documentHeight - 1 : visible.minY <= 1
        }

        var description: String {
            "document \(documentHeight), visible \(visible), flipped \(isFlipped)"
        }
    }

    private func scrolled(_ scrollView: NSScrollView) -> Scrolled? {
        scrollView.documentView.map { (document: NSView) in
            Scrolled(
                documentHeight: document.bounds.height,
                visible: scrollView.documentVisibleRect,
                isFlipped: document.isFlipped
            )
        }
    }

    /// The form's scroll view: the one with the tallest document.
    private func formScrollView(in view: NSView) throws -> NSScrollView {
        var found: [NSScrollView] = []
        func collect(_ view: NSView) {
            if let scrollView = view as? NSScrollView {
                found.append(scrollView)
            }
            view.subviews.forEach(collect)
        }
        collect(view)
        let tallest = found.max { first, second in
            (first.documentView?.bounds.height ?? 0) < (second.documentView?.bounds.height ?? 0)
        }
        return try #require(tallest, "no scroll view in the Agent tab")
    }

    private func scrollToBottom(_ scrollView: NSScrollView) {
        guard let document = scrollView.documentView else {
            return
        }
        let clip = scrollView.contentView
        let maxOffset = max(document.bounds.height - clip.bounds.height, 0)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: document.isFlipped ? maxOffset : 0))
        scrollView.reflectScrolledClipView(clip)
    }
}
