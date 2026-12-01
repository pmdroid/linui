import Foundation
@testable import LinUICore
import Testing

private let clock = Date(timeIntervalSince1970: 1_796_000_000)

/// Mark all as read for one inbox, and read, unread and archive for a
/// multi-selection (PAS-3060).
@MainActor
struct BulkInboxActionTests {
    private let statusRule = InboxRule(
        id: "status",
        name: "Status changes",
        conditions: InboxRuleConditions(notificationTypes: ["issueStatusChanged"])
    )

    @Test func markAllReadMarksOnlyTheBucketOnScreen() async {
        let remote = BatchRecorder()
        await remote.hold()
        let controller = makeController(remote)
        #expect(controller.outline.bucket(id: .project("atlas"))?.unreadCount == 3)
        #expect(controller.outline.bucket(id: .project("mobile"))?.unreadCount == 1)

        let task = controller.markAllRead(in: .project("atlas"), filter: .all)
        // Optimistic: the badge drops before Linear answers.
        #expect(controller.outline.bucket(id: .project("atlas"))?.unreadCount == 0)
        #expect(controller.outline.bucket(id: .project("mobile"))?.unreadCount == 1)
        #expect(controller.outline.all.unreadCount == 2)
        await remote.release()
        await task?.value
        #expect(await remote.calls == ["markRead a1,a2,muted"])
        #expect(controller.state.pending.isEmpty)
    }

    @Test func markAllReadHonorsTheUnreadFilterAndSkipsMutedRows() async {
        let remote = BatchRecorder()
        let controller = makeController(remote, rules: [statusRule])
        // The muted status change is unread but in no bucket but Muted.
        #expect(controller.outline.muted.items.map(\.id) == ["muted"])
        #expect(InboxMarkAll.targets(in: controller.outline, bucket: .all, filter: .unread)
            == ["a1", "a2", "m1", "loose"])

        await controller.markAllRead(in: .all, filter: .unread)?.value
        #expect(controller.outline.all.unreadCount == 0)
        #expect(controller.item(id: "muted")?.isUnread == true)
        #expect(await remote.calls == ["markRead a1,a2,m1,loose"])
    }

    @Test func markAllReadWithNothingUnreadSendsNothing() async {
        let remote = BatchRecorder()
        let controller = makeController(remote)
        await controller.markAllRead(in: .project("atlas"), filter: .all)?.value
        #expect(controller.markAllRead(in: .project("atlas"), filter: .all) == nil)
        #expect(InboxMarkAll.targets(in: controller.outline, bucket: .project("atlas"), filter: .all).isEmpty)
        #expect(await remote.calls == ["markRead a1,a2,muted"])
    }

    @Test func aFailedMarkAllReadPutsEveryRowBack() async {
        let controller = makeController(BatchRecorder(failing: true))
        await controller.markAllRead(in: .all, filter: .all)?.value
        #expect(controller.outline.all.unreadCount == 5)
        #expect(controller.failure?.message == "Couldn’t mark 5 notifications as read. Linear said no.")
    }

    @Test func bulkUnreadSkipsRowsThatAreAlreadyUnread() async {
        let remote = BatchRecorder()
        await remote.hold()
        let controller = makeController(remote)
        let task = controller.setRead(false, ids: ["read1", "a1", "read2", "read1"])
        #expect(controller.item(id: "read1")?.isUnread == true)
        #expect(controller.item(id: "read2")?.isUnread == true)
        await remote.release()
        await task?.value
        #expect(await remote.calls == ["markUnread read1,read2"])
        #expect(controller.setRead(false, ids: ["a1"]) == nil)
    }

    @Test func aFailedBulkUnreadPutsEveryRowBack() async {
        let controller = makeController(BatchRecorder(failing: true))
        await controller.setRead(false, ids: ["read1", "read2"])?.value
        #expect(controller.item(id: "read1")?.isUnread == false)
        #expect(controller.item(id: "read2")?.isUnread == false)
        #expect(controller.failure?.message == "Couldn’t mark 2 notifications as unread. Linear said no.")
    }

    @Test func bulkArchiveAcrossProjectsHasOneUndo() async {
        let remote = BatchRecorder()
        var learned: [[InboxItem.ID]] = []
        let controller = makeController(remote)
        controller.onUserArchive = { learned.append($0.map(\.id)) }
        let task = controller.archive(ids: ["a1", "m1", "loose", "a1"])
        #expect(controller.item(id: "a1") == nil)
        #expect(controller.item(id: "m1") == nil)
        #expect(controller.undoableArchive?.message == "Archived 3 notifications")
        await task?.value
        #expect(await remote.calls == ["archive a1,m1,loose"])
        #expect(learned == [["a1", "m1", "loose"]])

        await controller.undoArchive()?.value
        #expect(Set(controller.items.map(\.id)).isSuperset(of: ["a1", "m1", "loose"]))
        #expect(await remote.calls.last == "unarchive a1,m1,loose")
        #expect(controller.undoableArchive == nil)
    }

    @Test func aFailedBulkArchiveBringsEveryRowBack() async {
        let controller = makeController(BatchRecorder(failing: true))
        await controller.archive(ids: ["a1", "m1"])?.value
        #expect(controller.item(id: "a1") != nil)
        #expect(controller.item(id: "m1") != nil)
        #expect(controller.undoableArchive == nil)
        #expect(controller.failure?.message == "Couldn’t archive 2 notifications. Linear said no.")
    }

    @Test func archivingOneSelectedRowWorksLikeArchive() async {
        let remote = BatchRecorder()
        let controller = makeController(remote)
        await controller.archive(ids: ["a1", "missing"])?.value
        #expect(controller.undoableArchive?.message == "Archived “Title a1”")
        #expect(await remote.calls == ["archiveOne a1"])
        #expect(controller.archive(ids: ["missing"]) == nil)
    }

    @Test func mutedRowsTakeBulkActionsToo() async {
        let remote = BatchRecorder()
        let controller = makeController(remote, rules: [statusRule])
        await controller.setRead(true, ids: ["muted"])?.value
        #expect(controller.outline.muted.items.first?.isUnread == false)
        await controller.archive(ids: ["muted", "read1"])?.value
        #expect(controller.outline.muted.items.isEmpty)
        #expect(await remote.calls == ["markRead muted", "archive muted,read1"])
    }

    private func makeController(_ remote: BatchRecorder, rules: [InboxRule] = []) -> InboxController {
        InboxController(
            items: bulkRows(),
            actions: remote,
            rules: rules,
            undoWindow: .seconds(60),
            now: { clock }
        )
    }
}

struct InboxMultiSelectionTests {
    private let order = ["a", "b", "c", "d", "e"]

    @Test func aClickPicksOneRow() {
        var selection = InboxMultiSelection("a")
        #expect(selection.update(to: ["c"], open: "a", order: order) == "c")
        #expect(selection.ids == ["c"])
    }

    @Test func commandClickAddsAndTheNewRowOpens() {
        var selection = InboxMultiSelection("a")
        #expect(selection.update(to: ["a", "d"], open: "a", order: order) == "d")
        #expect(selection.update(to: ["a", "d", "b"], open: "d", order: order) == "b")
        // Dropping the open row opens the latest pick that is left.
        #expect(selection.update(to: ["a", "d"], open: "b", order: order) == "d")
        #expect(selection.update(to: ["a"], open: "d", order: order) == "a")
    }

    @Test func shiftClickOpensTheClickedEndOfTheRange() {
        var selection = InboxMultiSelection("b")
        #expect(selection.update(to: ["b", "c", "d"], open: "b", order: order) == "d")
        var upward = InboxMultiSelection("d")
        #expect(upward.update(to: ["b", "c", "d"], open: "d", order: order) == "b")
    }

    @Test func selectAllKeepsTheOpenRow() {
        var selection = InboxMultiSelection("c")
        #expect(selection.update(to: Set(order), open: "c", order: order) == "c")
        #expect(selection.ordered(in: order, open: "c") == order)
    }

    @Test func aRowOpenedElsewhereStartsANewSelection() {
        var selection = InboxMultiSelection("a")
        selection.update(to: ["a", "b"], open: "a", order: order)
        // An archive moved the open row to "e".
        #expect(selection.ids(open: "e") == ["e"])
        #expect(selection.update(to: ["e", "c"], open: "e", order: order) == "c")
        #expect(selection.ids == ["e", "c"])
        #expect(selection.update(to: [], open: "c", order: order) == nil)
        #expect(selection.ids(open: nil).isEmpty)
    }
}

@MainActor
struct SampleInboxBulkTests {
    @Test func batchedReadUnreadArchiveAndUndoShowInTheNextPoll() async throws {
        let inbox = SampleInbox(items: bulkRows(), now: { clock })
        try await inbox.markRead(notificationIDs: ["a1", "m1"])
        try await inbox.markUnread(notificationIDs: ["read1"])
        var rows = try await inbox.fetchInbox().items
        #expect(rows.filter(\.isUnread).map(\.id) == ["a2", "loose", "read1", "muted"])

        let archived = try await inbox.archive(notificationIDs: ["a1", "m1", "loose"])
        #expect(Set(archived) == ["a1", "m1", "loose"])
        rows = try await inbox.fetchInbox().items
        #expect(rows.map(\.id) == ["a2", "read1", "read2", "muted"])

        try await inbox.unarchive(notificationIDs: archived)
        #expect(try await inbox.fetchInbox().items.count == 7)
    }

    @Test func theControllerOverTheSampleInboxRunsWithoutTheNetwork() async throws {
        let inbox = SampleInbox(items: bulkRows(), now: { clock })
        let controller = InboxController(items: bulkRows(), actions: inbox, now: { clock })
        await controller.markAllRead(in: .project("atlas"), filter: .all)?.value
        await controller.archive(ids: ["m1", "loose"])?.value
        await controller.setRead(false, ids: ["a1"])?.value
        let rows = try await inbox.fetchInbox().items
        #expect(rows.map(\.id) == ["a1", "a2", "read1", "read2", "muted"])
        #expect(rows.filter(\.isUnread).map(\.id) == ["a1"])
    }
}

private struct ActionFailed: LocalizedError {
    var errorDescription: String? {
        "Linear said no."
    }
}

/// Records batched calls. `hold()` makes calls wait until `release()`.
private actor BatchRecorder: InboxActionPerforming {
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

    func snooze(notificationID _: String, until _: Date) async throws {}

    func archive(notificationID: String) async throws -> [String] {
        try await record("archiveOne \(notificationID)")
        return [notificationID]
    }

    func archiveAll(issueID _: String) async throws -> [String] {
        []
    }

    func unarchive(notificationIDs: [String]) async throws {
        try await record("unarchive \(notificationIDs.joined(separator: ","))")
    }

    func markRead(notificationIDs: [String]) async throws {
        try await record("markRead \(notificationIDs.joined(separator: ","))")
    }

    func markUnread(notificationIDs: [String]) async throws {
        try await record("markUnread \(notificationIDs.joined(separator: ","))")
    }

    func archive(notificationIDs: [String]) async throws -> [String] {
        try await record("archive \(notificationIDs.joined(separator: ","))")
        return notificationIDs
    }
}

/// Two Atlas rows, one Mobile row, a row without a project, two read rows
/// and a status change a mute rule can hide. Newest first.
private func bulkRows() -> [InboxItem] {
    [
        bulkRow("a1", project: "atlas", minutesAgo: 1),
        bulkRow("a2", project: "atlas", minutesAgo: 2),
        bulkRow("m1", project: "mobile", minutesAgo: 3),
        bulkRow("loose", minutesAgo: 4),
        bulkRow("read1", project: "atlas", minutesAgo: 5, read: true),
        bulkRow("read2", project: "mobile", minutesAgo: 6, read: true),
        bulkRow("muted", project: "atlas", minutesAgo: 7, type: "issueStatusChanged"),
    ]
}

private func bulkRow(
    _ id: String,
    project: String? = nil,
    minutesAgo: Int,
    read: Bool = false,
    type: String = "issueComment"
) -> InboxItem {
    InboxItem(
        id: id,
        type: type,
        category: .issue,
        readAt: read ? clock : nil,
        createdAt: clock.addingTimeInterval(-60 * Double(minutesAgo)),
        actor: Person(id: "actor", displayName: "Maya Chen", avatarURL: nil),
        title: "Title \(id)",
        issueID: "issue-\(id)",
        projectID: project,
        projectName: project.map { $0 == "atlas" ? "Atlas Sync" : "Mobile" }
    )
}
