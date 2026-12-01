import Foundation
import Observation

/// The Linear calls behind the inbox actions. `LinearAPI` sends them to Linear;
/// `SampleInbox` keeps them in memory for the sample workspace.
public protocol InboxActionPerforming: Sendable {
    /// Marks the row's whole notification group read or unread.
    func setRead(_ read: Bool, notificationID: String) async throws
    /// Snoozes the row's whole notification group until `until`.
    func snooze(notificationID: String, until: Date) async throws
    /// Archives one notification. Returns the archived notification ids.
    func archive(notificationID: String) async throws -> [String]
    /// Archives every notification about an issue. Returns the archived notification ids.
    func archiveAll(issueID: String) async throws -> [String]
    /// Undoes an archive.
    func unarchive(notificationIDs: [String]) async throws
    /// Marks several rows' notification groups read, for "Mark all read".
    func markRead(notificationIDs: [String]) async throws
}

public extension InboxActionPerforming {
    /// One `setRead` per row. `LinearInboxActions` sends a single batched request instead.
    func markRead(notificationIDs: [String]) async throws {
        for id in notificationIDs {
            try await setRead(true, notificationID: id)
        }
    }
}

/// An archive that can still be undone.
public struct ArchiveUndo: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var items: [InboxItem]
    public var message: String
}

/// A failed action, shown to the user after the affected rows have been put back.
public struct InboxActionFailure: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var message: String
}

/// Runs inbox actions optimistically: the rows change at once, the Linear call runs in
/// the background, and a failed call puts the rows back and reports a failure.
@MainActor
@Observable
public final class InboxController {
    public private(set) var state: InboxState {
        didSet {
            outline = InboxOrganizer.outline(for: state.items)
        }
    }

    /// Sidebar buckets and their unread counts, recomputed on every change.
    public private(set) var outline: InboxOutline
    public private(set) var failure: InboxActionFailure?

    public var undoableArchive: ArchiveUndo? {
        openArchive?.undo
    }

    public let undoWindow: Duration
    private let actions: any InboxActionPerforming
    private let now: @Sendable () -> Date
    private let onConfirmed: @MainActor () -> Void
    @ObservationIgnored private var undoExpiry: Task<Void, Never>?
    private var openArchive: OpenArchive?

    private struct OpenArchive {
        var undo: ArchiveUndo
        /// Resolves to the archived notification ids, or `nil` if the archive failed.
        var request: Task<[String]?, Never>
    }

    public init(
        items: [InboxItem],
        actions: any InboxActionPerforming,
        undoWindow: Duration = .seconds(5),
        now: @escaping @Sendable () -> Date = { Date() },
        onConfirmed: @escaping @MainActor () -> Void = {}
    ) {
        let state = InboxState(items: items)
        self.state = state
        outline = InboxOrganizer.outline(for: state.items)
        self.actions = actions
        self.undoWindow = undoWindow
        self.now = now
        self.onConfirmed = onConfirmed
    }

    public var items: [InboxItem] {
        state.items
    }

    public func item(id: InboxItem.ID) -> InboxItem? {
        state.item(id: id)
    }

    /// Takes a fresh poll result. Changes still in flight stay applied on top of it.
    public func applyPoll(_ items: [InboxItem]) {
        state.replaceServerItems(items)
    }

    public func dismissFailure() {
        failure = nil
    }

    // MARK: Read and unread

    @discardableResult
    public func setRead(_ read: Bool, id: InboxItem.ID) -> Task<Void, Never>? {
        guard let item = state.item(id: id), item.isUnread == read else {
            return nil
        }
        let token = state.begin(.setReadAt(ids: [id], readAt: read ? now() : nil))
        let actions = actions
        return Task {
            do {
                try await actions.setRead(read, notificationID: id)
                state.confirm(token)
                onConfirmed()
            } catch {
                state.rollBack(token)
                report(read ? "mark “\(item.title)” as read" : "mark “\(item.title)” as unread", error)
            }
        }
    }

    /// Marks every listed unread row read in one change, for the menu bar's
    /// "Mark all read". Rows that are already read are skipped.
    @discardableResult
    public func markRead(ids: [InboxItem.ID]) -> Task<Void, Never>? {
        var seen = Set<InboxItem.ID>()
        let unread = ids.filter { id in
            state.item(id: id)?.isUnread == true && seen.insert(id).inserted
        }
        guard !unread.isEmpty else {
            return nil
        }
        let token = state.begin(.setReadAt(ids: seen, readAt: now()))
        let actions = actions
        return Task {
            do {
                try await actions.markRead(notificationIDs: unread)
                state.confirm(token)
                onConfirmed()
            } catch {
                state.rollBack(token)
                let what = unread.count == 1 ? "1 notification" : "\(unread.count) notifications"
                report("mark \(what) as read", error)
            }
        }
    }

    @discardableResult
    public func toggleRead(id: InboxItem.ID) -> Task<Void, Never>? {
        guard let item = state.item(id: id) else {
            return nil
        }
        return setRead(item.isUnread, id: id)
    }

    /// Call when a row is opened. Marks it read when the setting is on.
    @discardableResult
    public func didOpen(id: InboxItem.ID?, autoMarkRead: Bool) -> Task<Void, Never>? {
        guard autoMarkRead, let id else {
            return nil
        }
        return setRead(true, id: id)
    }

    // MARK: Snooze

    @discardableResult
    public func snooze(id: InboxItem.ID, until: Date) -> Task<Void, Never>? {
        guard let item = state.item(id: id) else {
            return nil
        }
        guard SnoozePreset.validCustomDate(until, now: now()) != nil else {
            failure = InboxActionFailure(id: UUID(), message: "Pick a snooze time in the future.")
            return nil
        }
        let token = state.begin(.hide(ids: [id]))
        let actions = actions
        return Task {
            do {
                try await actions.snooze(notificationID: id, until: until)
                state.confirm(token)
                onConfirmed()
            } catch {
                state.rollBack(token)
                report("snooze “\(item.title)”", error)
            }
        }
    }

    @discardableResult
    public func snooze(
        id: InboxItem.ID,
        preset: SnoozePreset,
        calendar: Calendar = .current
    ) -> Task<Void, Never>? {
        snooze(id: id, until: preset.date(from: now(), calendar: calendar))
    }

    // MARK: Archive

    @discardableResult
    public func archive(id: InboxItem.ID) -> Task<Void, Never>? {
        guard let item = state.item(id: id) else {
            return nil
        }
        let actions = actions
        return runArchive(
            items: [item],
            message: "Archived “\(item.title)”",
            failureAction: "archive “\(item.title)”"
        ) {
            try await actions.archive(notificationID: id)
        }
    }

    /// Archives every row about the same issue as `id`.
    @discardableResult
    public func archiveAllForIssue(of id: InboxItem.ID) -> Task<Void, Never>? {
        guard let item = state.item(id: id), let issueID = item.issueID else {
            return nil
        }
        let rows = state.items.filter { $0.issueID == issueID }
        let name = item.issueIdentifier ?? item.title
        let actions = actions
        return runArchive(
            items: rows,
            message: rows.count == 1 ? "Archived 1 notification for \(name)"
                : "Archived \(rows.count) notifications for \(name)",
            failureAction: "archive the notifications for \(name)"
        ) {
            try await actions.archiveAll(issueID: issueID)
        }
    }

    /// Puts the last archived rows back and unarchives them in Linear.
    @discardableResult
    public func undoArchive() -> Task<Void, Never>? {
        guard let open = openArchive else {
            return nil
        }
        openArchive = nil
        undoExpiry?.cancel()
        let token = state.begin(.restore(open.undo.items))
        let actions = actions
        let fallbackIDs = open.undo.items.map(\.id)
        return Task {
            guard let archived = await open.request.value else {
                // The archive itself failed and its rows are already back.
                state.rollBack(token)
                return
            }
            do {
                try await actions.unarchive(notificationIDs: archived.isEmpty ? fallbackIDs : archived)
                state.confirm(token)
                onConfirmed()
            } catch {
                state.rollBack(token)
                report("undo the archive", error)
            }
        }
    }

    private func runArchive(
        items rows: [InboxItem],
        message: String,
        failureAction: String,
        perform: @escaping @Sendable () async throws -> [String]
    ) -> Task<Void, Never> {
        let undo = ArchiveUndo(id: UUID(), items: rows, message: message)
        let token = state.begin(.hide(ids: Set(rows.map(\.id))))
        let request = Task { () -> [String]? in
            do {
                let archived = try await perform()
                state.confirm(token)
                onConfirmed()
                return archived
            } catch {
                state.rollBack(token)
                if openArchive?.undo.id == undo.id {
                    openArchive = nil
                    undoExpiry?.cancel()
                }
                report(failureAction, error)
                return nil
            }
        }
        openArchive = OpenArchive(undo: undo, request: request)
        scheduleUndoExpiry(for: undo.id)
        return Task {
            _ = await request.value
        }
    }

    private func scheduleUndoExpiry(for undoID: UUID) {
        undoExpiry?.cancel()
        let window = undoWindow
        undoExpiry = Task {
            try? await Task.sleep(for: window)
            guard !Task.isCancelled, openArchive?.undo.id == undoID else {
                return
            }
            openArchive = nil
        }
    }

    private func report(_ action: String, _ error: any Error) {
        let reason = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        failure = InboxActionFailure(id: UUID(), message: "Couldn’t \(action). \(reason)")
    }
}
