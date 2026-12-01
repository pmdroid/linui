import Foundation
@testable import LinUICore
import Testing

private let clock = Date(timeIntervalSince1970: 1_796_000_000)

struct InboxStateTests {
    @Test func pendingChangesShowAtOnceAndRollBackRestoresTheRow() {
        var state = InboxState(items: [row("a"), row("b")])
        let token = state.begin(.setReadAt(ids: ["a"], readAt: clock))
        #expect(state.item(id: "a")?.isUnread == false)
        #expect(state.serverItems.first { $0.id == "a" }?.isUnread == true)

        state.rollBack(token)
        #expect(state.item(id: "a")?.isUnread == true)
        #expect(state.pending.isEmpty)
    }

    @Test func confirmFoldsTheChangeIntoTheServerRows() {
        var state = InboxState(items: [row("a"), row("b")])
        let token = state.begin(.hide(ids: ["a"]))
        state.confirm(token)
        #expect(state.pending.isEmpty)
        #expect(state.serverItems.map(\.id) == ["b"])
        #expect(state.items.map(\.id) == ["b"])
    }

    @Test func aPollDuringAMutationKeepsThePendingChangeOnTop() {
        var state = InboxState(items: [row("a")])
        let token = state.begin(.setReadAt(ids: ["a"], readAt: clock))
        state.replaceServerItems([row("a"), row("c")])
        #expect(state.item(id: "a")?.isUnread == false)
        #expect(state.item(id: "c")?.isUnread == true)
        #expect(state.isPending(token))
    }

    @Test func aConfirmedChangeOutlivesOneStalePoll() {
        var state = InboxState(items: [row("a"), row("b")])
        let token = state.begin(.hide(ids: ["a"]))
        state.confirm(token)
        // This poll left before Linear archived the row.
        state.replaceServerItems([row("a"), row("b")])
        #expect(state.items.map(\.id) == ["b"])
        // The next poll is trusted again, even if the row came back on the server.
        state.replaceServerItems([row("a"), row("b")])
        #expect(Set(state.items.map(\.id)) == ["a", "b"])
    }

    @Test func laterChangesWinOverSettlingOnes() {
        var state = InboxState(items: [row("a")])
        let read = state.begin(.setReadAt(ids: ["a"], readAt: clock))
        state.confirm(read)
        _ = state.begin(.setReadAt(ids: ["a"], readAt: nil))
        #expect(state.item(id: "a")?.isUnread == true)
    }

    @Test func restoreAfterHideBringsTheRowsBackWithoutDuplicates() {
        var state = InboxState(items: [row("a"), row("b")])
        let hide = state.begin(.hide(ids: ["a", "b"]))
        _ = state.begin(.restore([row("a"), row("b")]))
        #expect(Set(state.items.map(\.id)) == ["a", "b"])
        state.confirm(hide)
        #expect(Set(state.items.map(\.id)) == ["a", "b"])
        state.replaceServerItems([row("a")])
        #expect(state.items.count(where: { $0.id == "a" }) == 1)
    }

    @Test func selectionMovesToTheNextRemainingRow() {
        let items = ["a", "b", "c", "d"].map { row($0) }
        #expect(InboxSelection.next(after: "b", in: items, removing: ["b"]) == "c")
        #expect(InboxSelection.next(after: "b", in: items, removing: ["b", "c"]) == "d")
        #expect(InboxSelection.next(after: "d", in: items, removing: ["d"]) == "c")
        #expect(InboxSelection.next(after: "a", in: items, removing: ["a", "b", "c", "d"]) == nil)
        #expect(InboxSelection.next(after: "a", in: items, removing: ["c"]) == "a")
        #expect(InboxSelection.next(after: nil, in: items, removing: ["a"]) == nil)
    }
}

struct SnoozePresetTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return calendar.date(from: components) ?? .distantPast
    }

    @Test func oneHourIsSixtyMinutesFromNow() {
        let now = date(2026, 12, 1, 16, 30)
        #expect(SnoozePreset.oneHour.date(from: now, calendar: calendar) == now.addingTimeInterval(3600))
    }

    @Test func tomorrowIsNineOnTheNextDay() {
        #expect(SnoozePreset.tomorrow.date(from: date(2026, 12, 1, 23, 50), calendar: calendar)
            == date(2026, 12, 2, 9))
        #expect(SnoozePreset.tomorrow.date(from: date(2026, 12, 31, 7), calendar: calendar)
            == date(2027, 1, 1, 9))
    }

    @Test func nextWeekIsTheNextMondayMorning() {
        // 2026-12-01 is a Tuesday.
        #expect(SnoozePreset.nextWeek.date(from: date(2026, 12, 1, 10), calendar: calendar)
            == date(2026, 12, 7, 9))
        // Sunday goes to the following day.
        #expect(SnoozePreset.nextWeek.date(from: date(2026, 12, 6, 10), calendar: calendar)
            == date(2026, 12, 7, 9))
        // Monday morning goes a full week ahead, not to later the same day.
        #expect(SnoozePreset.nextWeek.date(from: date(2026, 12, 7, 8), calendar: calendar)
            == date(2026, 12, 14, 9))
    }

    @Test func tomorrowKeepsNineAcrossADaylightSavingChange() {
        // Berlin moves to summer time on 2027-03-28.
        #expect(SnoozePreset.tomorrow.date(from: date(2027, 3, 27, 20), calendar: calendar)
            == date(2027, 3, 28, 9))
    }

    @Test func customDatesMustBeInTheFuture() {
        let now = date(2026, 12, 1, 12)
        #expect(SnoozePreset.validCustomDate(now.addingTimeInterval(60), now: now) != nil)
        #expect(SnoozePreset.validCustomDate(now, now: now) == nil)
        #expect(SnoozePreset.validCustomDate(now.addingTimeInterval(-60), now: now) == nil)
        #expect(SnoozePreset.defaultCustomDate(from: now, calendar: calendar) == date(2026, 12, 2, 9))
    }
}

@MainActor
struct InboxControllerTests {
    @Test func markReadUpdatesUnreadCountsBeforeLinearAnswers() async {
        let remote = RecordingActions()
        await remote.hold()
        let controller = makeController(remote)
        #expect(controller.outline.all.unreadCount == 3)
        #expect(controller.outline.bucket(id: .project("atlas"))?.unreadCount == 2)

        let task = controller.setRead(true, id: "a")
        #expect(controller.outline.all.unreadCount == 2)
        #expect(controller.outline.bucket(id: .project("atlas"))?.unreadCount == 1)

        await remote.release()
        await task?.value
        #expect(await remote.calls == ["read a true"])
        #expect(controller.state.pending.isEmpty)
        #expect(controller.item(id: "a")?.isUnread == false)
    }

    @Test func aFailedMarkReadRevertsTheRowAndReportsIt() async {
        let remote = RecordingActions(failing: true)
        let controller = makeController(remote)
        await controller.setRead(true, id: "a")?.value
        #expect(controller.item(id: "a")?.isUnread == true)
        #expect(controller.outline.all.unreadCount == 3)
        #expect(controller.failure?.message == "Couldn’t mark “Title a” as read. Linear said no.")
        controller.dismissFailure()
        #expect(controller.failure == nil)
    }

    @Test func toggleReadMarksUnreadAndSkipsNoOps() async {
        let remote = RecordingActions()
        let controller = makeController(remote)
        await controller.toggleRead(id: "seen")?.value
        #expect(controller.item(id: "seen")?.isUnread == true)
        #expect(controller.setRead(true, id: "missing") == nil)
        #expect(controller.setRead(false, id: "seen") == nil)
        #expect(await remote.calls == ["read seen false"])
    }

    /// Rows and unread counts change only after the List's selection callback (`didOpen`) returns.
    @Test func autoMarkReadFollowsTheSettingAfterTheSelectionCallback() async {
        let remote = RecordingActions()
        let controller = makeController(remote)
        #expect(controller.didOpen(id: "a", autoMarkRead: false) == nil)
        let (outline, opening) = (controller.outline, controller.didOpen(id: "a", autoMarkRead: true))
        #expect(controller.item(id: "a")?.isUnread == true && controller.outline == outline)
        await opening?.value
        #expect(controller.item(id: "a")?.isUnread == false)
        #expect(await remote.calls == ["read a true"])
    }

    @Test func snoozeHidesTheRowAndRollsBackOnFailure() async {
        let remote = RecordingActions()
        let controller = makeController(remote)
        let until = clock.addingTimeInterval(3600)
        await controller.snooze(id: "a", until: until)?.value
        #expect(controller.item(id: "a") == nil)
        #expect(await remote.calls == ["snooze a \(until.timeIntervalSince1970)"])

        let failing = makeController(RecordingActions(failing: true))
        await failing.snooze(id: "a", preset: .oneHour)?.value
        #expect(failing.item(id: "a") != nil)
        #expect(failing.failure?.message.hasPrefix("Couldn’t snooze “Title a”.") == true)
    }

    @Test func snoozeIntoThePastIsRefusedWithoutACall() async {
        let remote = RecordingActions()
        let controller = makeController(remote)
        #expect(controller.snooze(id: "a", until: clock) == nil)
        #expect(controller.item(id: "a") != nil)
        #expect(controller.failure != nil)
        #expect(await remote.calls.isEmpty)
    }

    @Test func archiveHidesTheRowAndUndoUnarchivesIt() async {
        let remote = RecordingActions()
        let controller = makeController(remote)
        await controller.archive(id: "a")?.value
        #expect(controller.item(id: "a") == nil)
        #expect(controller.outline.all.unreadCount == 2)
        #expect(controller.undoableArchive?.message == "Archived “Title a”")

        await controller.undoArchive()?.value
        #expect(controller.item(id: "a") != nil)
        #expect(controller.outline.all.unreadCount == 3)
        #expect(controller.undoableArchive == nil)
        #expect(await remote.calls == ["archive a", "unarchive a"])
        #expect(controller.undoArchive() == nil)
    }

    @Test func undoWhileTheArchiveIsInFlightWaitsForIt() async {
        let remote = RecordingActions()
        await remote.hold()
        let controller = makeController(remote)
        let archive = controller.archive(id: "a")
        let undo = controller.undoArchive()
        #expect(controller.item(id: "a") != nil)
        await remote.release()
        await archive?.value
        await undo?.value
        #expect(controller.item(id: "a") != nil)
        #expect(await remote.calls == ["archive a", "unarchive a"])
    }

    @Test func aFailedArchiveBringsTheRowBackAndDropsTheUndo() async {
        let controller = makeController(RecordingActions(failing: true))
        await controller.archive(id: "a")?.value
        #expect(controller.item(id: "a") != nil)
        #expect(controller.undoableArchive == nil)
        #expect(controller.failure?.message == "Couldn’t archive “Title a”. Linear said no.")
    }

    @Test func archiveAllForIssueHidesEveryRowOfThatIssue() async {
        let remote = RecordingActions()
        let controller = makeController(remote)
        await controller.archiveAllForIssue(of: "a")?.value
        #expect(controller.items.map(\.id) == ["c", "seen"])
        #expect(controller.undoableArchive?.message == "Archived 2 notifications for ARC-1")
        #expect(await remote.calls == ["archiveAll issue-1"])

        await controller.undoArchive()?.value
        #expect(Set(controller.items.map(\.id)) == ["a", "b", "c", "seen"])
        #expect(await remote.calls.last == "unarchive a,b")
        #expect(controller.archiveAllForIssue(of: "missing") == nil)
    }

    @Test func theUndoWindowCloses() async throws {
        let controller = makeController(RecordingActions(), undoWindow: .milliseconds(20))
        // The undo is offered as soon as the archive starts. Checking it after
        // awaiting the archive raced the 20 ms window on a busy CI runner.
        let archive = controller.archive(id: "a")
        #expect(controller.undoableArchive != nil)
        await archive?.value
        // Wait for the window to close, with a generous limit for loaded runners.
        let deadline = ContinuousClock.now + .seconds(5)
        while controller.undoableArchive != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(controller.undoableArchive == nil)
        #expect(controller.undoArchive() == nil)
    }

    @Test func aPollDuringAnArchiveDoesNotBringTheRowBack() async {
        let remote = RecordingActions()
        await remote.hold()
        let controller = makeController(remote)
        let task = controller.archive(id: "a")
        controller.applyPoll(sampleRows())
        #expect(controller.item(id: "a") == nil)
        await remote.release()
        await task?.value
        controller.applyPoll(sampleRows().filter { $0.id != "a" })
        #expect(controller.item(id: "a") == nil)
    }

    @Test func confirmedChangesAskForARefreshAndFailuresDoNot() async {
        var refreshes = 0
        let controller = InboxController(
            items: sampleRows(),
            actions: RecordingActions(),
            now: { clock },
            onConfirmed: { refreshes += 1 }
        )
        await controller.setRead(true, id: "a")?.value
        await controller.archive(id: "b")?.value
        #expect(refreshes == 2)

        var failedRefreshes = 0
        let failing = InboxController(
            items: sampleRows(),
            actions: RecordingActions(failing: true),
            now: { clock },
            onConfirmed: { failedRefreshes += 1 }
        )
        await failing.setRead(true, id: "a")?.value
        #expect(failedRefreshes == 0)
    }

    private func makeController(
        _ remote: RecordingActions,
        undoWindow: Duration = .seconds(60)
    ) -> InboxController {
        InboxController(items: sampleRows(), actions: remote, undoWindow: undoWindow, now: { clock })
    }

    private func sampleRows() -> [InboxItem] {
        [
            row("a", issueID: "issue-1", projectID: "atlas"),
            row("b", issueID: "issue-1", projectID: "atlas"),
            row("c", issueID: "issue-3"),
            row("seen", issueID: "issue-2", read: true),
        ]
    }
}

private struct ActionFailed: LocalizedError {
    var errorDescription: String? {
        "Linear said no."
    }
}

/// Records the calls it gets. `hold()` makes calls wait until `release()`.
private actor RecordingActions: InboxActionPerforming {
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
            throw ActionFailed()
        }
    }

    func setRead(_ read: Bool, notificationID: String) async throws {
        try await record("read \(notificationID) \(read)")
    }

    func snooze(notificationID: String, until: Date) async throws {
        try await record("snooze \(notificationID) \(until.timeIntervalSince1970)")
    }

    func archive(notificationID: String) async throws -> [String] {
        try await record("archive \(notificationID)")
        return [notificationID]
    }

    func archiveAll(issueID: String) async throws -> [String] {
        try await record("archiveAll \(issueID)")
        return ["a", "b"]
    }

    func unarchive(notificationIDs: [String]) async throws {
        try await record("unarchive \(notificationIDs.joined(separator: ","))")
    }
}

private func row(
    _ id: String,
    issueID: String? = nil,
    projectID: String? = nil,
    read: Bool = false
) -> InboxItem {
    InboxItem(
        id: id,
        type: "issueComment",
        category: .issue,
        readAt: read ? clock : nil,
        createdAt: clock.addingTimeInterval(-60),
        actor: Person(id: "actor", displayName: "Maya Chen", avatarURL: nil),
        title: "Title \(id)",
        issueID: issueID,
        issueIdentifier: issueID == "issue-1" ? "ARC-1" : nil,
        projectID: projectID,
        projectName: projectID.map { _ in "Atlas Sync" }
    )
}

struct SampleInboxTests {
    @Test func actionsShowUpInTheNextPoll() async throws {
        let inbox = SampleInbox(
            items: [row("a", issueID: "issue-1"), row("b", issueID: "issue-1"), row("c")],
            now: { clock }
        )
        try await inbox.setRead(true, notificationID: "a")
        #expect(try await inbox.fetchInbox().items.first { $0.id == "a" }?.isUnread == false)

        let archived = try await inbox.archiveAll(issueID: "issue-1")
        #expect(archived == ["a", "b"])
        #expect(try await inbox.fetchInbox().items.map(\.id) == ["c"])
        try await inbox.unarchive(notificationIDs: archived)
        #expect(try await Set(inbox.fetchInbox().items.map(\.id)) == ["a", "b", "c"])

        #expect(try await inbox.archive(notificationID: "c") == ["c"])
        #expect(try await inbox.fetchInbox().items.contains { $0.id == "c" } == false)
    }

    @Test func aSnoozedRowComesBackWhenItsTimePasses() async throws {
        let clockBox = ClockBox(clock)
        let inbox = SampleInbox(items: [row("a")], now: { clockBox.now })
        try await inbox.snooze(notificationID: "a", until: clock.addingTimeInterval(3600))
        #expect(try await inbox.fetchInbox().items.isEmpty)
        clockBox.now = clock.addingTimeInterval(3601)
        #expect(try await inbox.fetchInbox().items.map(\.id) == ["a"])
    }
}

private final class ClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ value: Date) {
        self.value = value
    }

    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
