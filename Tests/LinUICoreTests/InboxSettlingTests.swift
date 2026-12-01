import Foundation
@testable import LinUICore
import Testing

private let clock = Date(timeIntervalSince1970: 1_796_000_000)

/// Confirmed inbox changes stay on top of polls until a poll shows them, not
/// for a fixed number of polls (PAS-3072).
struct InboxSettlingTests {
    /// A poll that left before Linear archived the row, and the refresh right
    /// after the mutation, both still list it. Neither brings it back (PAS-3072).
    @Test func aConfirmedHideOutlivesStalePollsUntilAPollLeavesTheRowOut() {
        var state = InboxState(items: [row("a"), row("b")])
        let token = state.begin(.hide(ids: ["a"]))
        state.confirm(token, at: clock)
        for _ in 0 ..< 3 {
            state.replaceServerItems([row("a"), row("b")], at: clock)
            #expect(state.items.map(\.id) == ["b"])
        }
        state.replaceServerItems([row("b")], at: clock)
        #expect(state.settlingChanges.isEmpty)
        // Settled: if the row comes back later, for example unsnoozed, it shows.
        state.replaceServerItems([row("a"), row("b")], at: clock)
        #expect(Set(state.items.map(\.id)) == ["a", "b"])
    }

    @Test func aConfirmedReadOutlivesStalePollsUntilAPollShowsItRead() {
        var state = InboxState(items: [row("a")])
        let token = state.begin(.setReadAt(ids: ["a"], readAt: clock))
        state.confirm(token, at: clock)
        state.replaceServerItems([row("a")], at: clock)
        state.replaceServerItems([row("a")], at: clock)
        #expect(state.item(id: "a")?.isUnread == false)
        state.replaceServerItems([row("a", read: true)], at: clock)
        #expect(state.settlingChanges.isEmpty)
        // Marked unread elsewhere afterwards: the server wins.
        state.replaceServerItems([row("a")], at: clock)
        #expect(state.item(id: "a")?.isUnread == true)
    }

    @Test func eachPollSettlesTheRowsItShows() {
        var state = InboxState(items: [row("a"), row("b")])
        let token = state.begin(.setReadAt(ids: ["a", "b"], readAt: clock))
        state.confirm(token, at: clock)
        state.replaceServerItems([row("a", read: true), row("b")], at: clock)
        #expect(state.settlingChanges == [.setReadAt(ids: ["b"], readAt: clock)])
        state.replaceServerItems([row("a"), row("b")], at: clock)
        #expect(state.item(id: "a")?.isUnread == true)
        #expect(state.item(id: "b")?.isUnread == false)
    }

    @Test func pollsWinOnceTheSettlingTimeoutHasPassed() {
        var state = InboxState(items: [row("a")])
        let token = state.begin(.setReadAt(ids: ["a"], readAt: clock))
        state.confirm(token, at: clock)
        state.replaceServerItems([row("a")], at: clock.addingTimeInterval(InboxState.settlingTimeout - 1))
        #expect(state.item(id: "a")?.isUnread == false)
        state.replaceServerItems([row("a")], at: clock.addingTimeInterval(InboxState.settlingTimeout))
        #expect(state.item(id: "a")?.isUnread == true)
    }

    /// Read, then unread: once a poll shows the row unread, the older read
    /// must not come back on top of it.
    @Test func aNewerConfirmedChangeReplacesAnOlderOneOnTheSameRow() {
        var state = InboxState(items: [row("a")])
        let read = state.begin(.setReadAt(ids: ["a"], readAt: clock))
        state.confirm(read, at: clock)
        let unread = state.begin(.setReadAt(ids: ["a"], readAt: nil))
        state.confirm(unread, at: clock)
        state.replaceServerItems([row("a")], at: clock)
        #expect(state.settlingChanges.isEmpty)
        #expect(state.item(id: "a")?.isUnread == true)
    }

    @Test func aConfirmedRestoreStaysUntilAPollListsTheRowAgain() {
        var state = InboxState(items: [row("b")])
        let token = state.begin(.restore([row("a")]))
        state.confirm(token, at: clock)
        state.replaceServerItems([row("b")], at: clock)
        #expect(Set(state.items.map(\.id)) == ["a", "b"])
        state.replaceServerItems([row("a"), row("b")], at: clock)
        #expect(state.settlingChanges.isEmpty)
    }
}

@MainActor
struct InboxControllerSettlingTests {
    /// Auto-mark-read on open, with a poll in flight that answers after Linear
    /// confirmed the read and a refresh that still has the old state.
    @Test func stalePollsDoNotRevertAReadUntilLinearShowsIt() async {
        let remote = HeldActions()
        await remote.hold()
        let controller = controller(remote)
        let opening = controller.didOpen(id: "a", autoMarkRead: true)
        while await remote.calls.isEmpty {
            await Task.yield()
        }
        controller.applyPoll(sampleRows())
        #expect(controller.item(id: "a")?.isUnread == false)
        await remote.release()
        await opening?.value
        for _ in 0 ..< 3 {
            controller.applyPoll(sampleRows())
            #expect(controller.item(id: "a")?.isUnread == false)
            #expect(controller.outline.all.unreadCount == 2)
        }
        let readOnServer = sampleRows().map { row in
            var row = row
            row.readAt = row.id == "a" ? clock : row.readAt
            return row
        }
        controller.applyPoll(readOnServer)
        #expect(controller.state.settlingChanges.isEmpty)
        #expect(controller.item(id: "a")?.isUnread == false)
    }

    @Test func stalePollsDoNotBringASnoozedRowBack() async {
        let controller = controller(HeldActions())
        await controller.snooze(id: "a", until: clock.addingTimeInterval(3600))?.value
        controller.applyPoll(sampleRows())
        controller.applyPoll(sampleRows())
        #expect(controller.item(id: "a") == nil)
    }

    /// The banner hides itself, but the failure stays until the user dismisses it.
    @Test func theLastFailureOutlivesTheBanner() async {
        let controller = controller(HeldActions(failing: true))
        await controller.setRead(true, id: "a")?.value
        let failure = controller.failure
        #expect(failure != nil)
        controller.hideFailureBanner()
        #expect(controller.failure == nil)
        #expect(controller.lastFailure == failure)
        controller.showLastFailure()
        #expect(controller.failure == failure)
        controller.dismissFailure()
        #expect(controller.failure == nil && controller.lastFailure == nil)

        controller.reportFailure("mark the notification as read", LinearSaidNo())
        #expect(controller.lastFailure?.message == "Couldn’t mark the notification as read. Linear said no.")
    }

    private func controller(_ remote: HeldActions) -> InboxController {
        InboxController(items: sampleRows(), actions: remote, now: { clock })
    }

    private func sampleRows() -> [InboxItem] {
        [row("a"), row("b"), row("c"), row("seen", read: true)]
    }
}

private struct LinearSaidNo: LocalizedError {
    var errorDescription: String? {
        "Linear said no."
    }
}

/// Records calls. `hold()` makes calls wait until `release()`.
private actor HeldActions: InboxActionPerforming {
    private(set) var calls: [String] = []
    private let failing: Bool
    private var holding = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(failing: Bool = false) {
        self.failing = failing
    }

    func hold() {
        holding = true
    }

    func release() {
        holding = false
        let resumed = waiting
        waiting = []
        resumed.forEach { $0.resume() }
    }

    private func record(_ call: String) async throws {
        calls.append(call)
        if holding {
            await withCheckedContinuation { waiting.append($0) }
        }
        if failing {
            throw LinearSaidNo()
        }
    }

    func setRead(_ read: Bool, notificationID: String) async throws {
        try await record("read \(notificationID) \(read)")
    }

    func snooze(notificationID: String, until _: Date) async throws {
        try await record("snooze \(notificationID)")
    }

    func archive(notificationID: String) async throws -> [String] {
        try await record("archive \(notificationID)")
        return [notificationID]
    }

    func archiveAll(issueID: String) async throws -> [String] {
        try await record("archiveAll \(issueID)")
        return []
    }

    func unarchive(notificationIDs: [String]) async throws {
        try await record("unarchive \(notificationIDs.joined(separator: ","))")
    }
}

private func row(_ id: String, read: Bool = false) -> InboxItem {
    InboxItem(
        id: id,
        type: "issueComment",
        category: .issue,
        readAt: read ? clock : nil,
        createdAt: clock.addingTimeInterval(-60),
        actor: Person(id: "actor", displayName: "Maya Chen", avatarURL: nil),
        title: "Title \(id)"
    )
}
