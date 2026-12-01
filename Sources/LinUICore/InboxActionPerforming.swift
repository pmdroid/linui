import Foundation

/// The Linear calls behind the inbox actions. `LinearAPI` sends them to Linear;
/// `SampleInbox` keeps them in memory for the sample workspace.
public protocol InboxActionPerforming: Sendable {
    /// Marks the row's whole notification group read or unread.
    func setRead(_ read: Bool, notificationID: String) async throws
    /// Snoozes the row's whole notification group until `until`.
    func snooze(notificationID: String, until: Date) async throws
    /// Archives the row's whole notification group. Returns the archived
    /// notification ids, which `unarchive` takes to undo it.
    func archive(notificationID: String) async throws -> [String]
    /// Archives every notification about an issue. Returns the archived notification ids.
    func archiveAll(issueID: String) async throws -> [String]
    /// Undoes an archive.
    func unarchive(notificationIDs: [String]) async throws
    /// Marks several rows' notification groups read, for "Mark all read" and
    /// bulk actions.
    func markRead(notificationIDs: [String]) async throws
    /// Marks several rows' notification groups unread.
    func markUnread(notificationIDs: [String]) async throws
    /// Archives several rows' notification groups. Returns the archived notification ids.
    func archive(notificationIDs: [String]) async throws -> [String]
}

public extension InboxActionPerforming {
    /// One `setRead` per row. `LinearInboxActions` and `SampleInbox` batch these
    /// instead.
    func markRead(notificationIDs: [String]) async throws {
        for id in notificationIDs {
            try await setRead(true, notificationID: id)
        }
    }

    /// One `setRead(false:)` per row.
    func markUnread(notificationIDs: [String]) async throws {
        for id in notificationIDs {
            try await setRead(false, notificationID: id)
        }
    }

    /// One `archive(notificationID:)` per row.
    func archive(notificationIDs: [String]) async throws -> [String] {
        var archived: [String] = []
        for id in notificationIDs {
            archived += try await archive(notificationID: id)
        }
        return archived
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
