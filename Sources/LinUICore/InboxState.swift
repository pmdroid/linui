import Foundation

/// A local change to the inbox that the UI shows before Linear confirms it.
public enum InboxChange: Equatable, Sendable {
    /// Sets `readAt` on the listed rows. `nil` marks them unread.
    case setReadAt(ids: Set<InboxItem.ID>, readAt: Date?)
    /// Takes rows out of the inbox: archived, or snoozed until a later time.
    case hide(ids: Set<InboxItem.ID>)
    /// Puts rows back, for example when an archive is undone.
    case restore([InboxItem])

    func apply(to items: [InboxItem]) -> [InboxItem] {
        switch self {
        case let .setReadAt(ids, readAt):
            return items.map { item in
                guard ids.contains(item.id) else {
                    return item
                }
                var changed = item
                changed.readAt = readAt
                return changed
            }
        case let .hide(ids):
            return items.filter { !ids.contains($0.id) }
        case let .restore(restored):
            let restoredIDs = Set(restored.map(\.id))
            return items.filter { !restoredIDs.contains($0.id) } + restored
        }
    }
}

/// Inbox rows as the server last sent them, plus local changes on top.
///
/// `items` is what the UI shows: the server rows with every local change applied in
/// the order it was made. A failed change is dropped, which puts the affected rows
/// back as they were. A new poll replaces the server rows and keeps pending changes on
/// top, so a poll that lands during a mutation does not flash the old state.
///
/// A confirmed change stays on top for the next `settlingPolls` polls as well. A poll
/// that was already on its way when Linear applied the change still carries the old
/// state; the poll after it reflects the change on its own.
public struct InboxState: Equatable, Sendable {
    public typealias Token = Int

    /// How many polls a confirmed change stays applied on top of.
    public static let settlingPolls = 2

    public private(set) var serverItems: [InboxItem]
    public private(set) var pending: [PendingChange]
    /// Confirmed changes kept on top of the next polls, with the polls left.
    private var settling: [SettlingChange] = []
    private var nextToken: Token = 1

    public struct PendingChange: Equatable, Sendable {
        public var token: Token
        public var change: InboxChange
    }

    private struct SettlingChange: Equatable, Sendable {
        var change: PendingChange
        var pollsLeft: Int
    }

    public init(items: [InboxItem]) {
        serverItems = items
        pending = []
    }

    public var items: [InboxItem] {
        let changes = (settling.map(\.change) + pending).sorted { $0.token < $1.token }
        return changes.reduce(serverItems) { items, pending in
            pending.change.apply(to: items)
        }
    }

    public func item(id: InboxItem.ID) -> InboxItem? {
        items.first { $0.id == id }
    }

    /// Records an optimistic change and returns the token used to confirm or roll it back.
    public mutating func begin(_ change: InboxChange) -> Token {
        let token = nextToken
        nextToken += 1
        pending.append(PendingChange(token: token, change: change))
        return token
    }

    /// Linear accepted the change: keep it as part of the server state.
    public mutating func confirm(_ token: Token) {
        guard let index = pending.firstIndex(where: { $0.token == token }) else {
            return
        }
        let confirmed = pending.remove(at: index)
        serverItems = confirmed.change.apply(to: serverItems)
        settling.append(SettlingChange(change: confirmed, pollsLeft: Self.settlingPolls))
    }

    /// Linear rejected the change, or the request failed: drop it so the rows revert.
    public mutating func rollBack(_ token: Token) {
        pending.removeAll { $0.token == token }
    }

    /// Replaces the server rows with a fresh poll result. Pending changes stay on top,
    /// and so do confirmed changes that have not yet outlived `settlingPolls` polls.
    public mutating func replaceServerItems(_ items: [InboxItem]) {
        serverItems = items
        settling = settling.compactMap { entry in
            entry.pollsLeft > 1 ? SettlingChange(change: entry.change, pollsLeft: entry.pollsLeft - 1) : nil
        }
    }

    public func isPending(_ token: Token) -> Bool {
        pending.contains { $0.token == token }
    }
}

public extension InboxSelection {
    /// The row to select after `removed` leave the list: the next row below the
    /// current one that stays, else the closest one above, else nothing.
    static func next(
        after current: InboxItem.ID?,
        in items: [InboxItem],
        removing removed: Set<InboxItem.ID>
    ) -> InboxItem.ID? {
        guard let current, removed.contains(current) else {
            return current
        }
        guard let index = items.firstIndex(where: { $0.id == current }) else {
            return items.first { !removed.contains($0.id) }?.id
        }
        if let below = items[index...].first(where: { !removed.contains($0.id) }) {
            return below.id
        }
        return items[..<index].last { !removed.contains($0.id) }?.id
    }
}
