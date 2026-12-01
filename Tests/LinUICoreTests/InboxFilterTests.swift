import Foundation
@testable import LinUICore
import Testing

struct InboxFilterTests {
    @Test func unreadHidesReadRows() {
        let rows = [row("a"), row("b", read: true), row("c")]
        #expect(InboxFilter.all.apply(to: rows).map(\.id) == ["a", "b", "c"])
        #expect(InboxFilter.unread.apply(to: rows).map(\.id) == ["a", "c"])
    }

    @Test func eachBucketRemembersItsOwnFilter() {
        var filters = InboxFilters()
        #expect(filters[.all] == .all)
        filters[.project("atlas")] = .unread
        #expect(filters[.project("atlas")] == .unread)
        #expect(filters[.project("billing")] == .all)
        #expect(filters[.reviews] == .all)
        filters[.project("atlas")] = .all
        #expect(filters == InboxFilters())
    }

    @Test func selectionStaysWhileVisible() {
        let rows = [row("a"), row("b"), row("c")]
        #expect(InboxSelection.reconcile("b", visible: rows, previous: rows) == "b")
    }

    @Test func hiddenSelectionMovesToTheNextVisibleRow() {
        let previous = [row("a"), row("b", read: true), row("c"), row("d")]
        let visible = InboxFilter.unread.apply(to: previous)
        #expect(InboxSelection.reconcile("b", visible: visible, previous: previous) == "c")
    }

    @Test func hiddenLastRowMovesToThePreviousVisibleRow() {
        let previous = [row("a"), row("b"), row("c", read: true)]
        let visible = InboxFilter.unread.apply(to: previous)
        #expect(InboxSelection.reconcile("c", visible: visible, previous: previous) == "b")
    }

    @Test func missingSelectionPicksTheFirstRow() {
        let rows = [row("a"), row("b")]
        #expect(InboxSelection.reconcile(nil, visible: rows, previous: []) == "a")
        #expect(InboxSelection.reconcile("zzz", visible: rows, previous: []) == "a")
        #expect(InboxSelection.reconcile("a", visible: [], previous: rows) == nil)
    }
}

private func row(_ id: String, read: Bool = false) -> InboxItem {
    let created = Date(timeIntervalSince1970: 1_700_000_000)
    return InboxItem(
        id: id,
        type: "issueNewComment",
        category: .issue,
        readAt: read ? created : nil,
        createdAt: created,
        actor: Person(id: "u", displayName: "Maya Chen", avatarURL: nil),
        title: "Title \(id)"
    )
}
