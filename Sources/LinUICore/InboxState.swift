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

    /// The rows this change is about.
    var ids: Set<InboxItem.ID> {
        switch self {
        case let .setReadAt(ids, _), let .hide(ids):
            ids
        case let .restore(items):
            Set(items.map(\.id))
        }
    }

    /// The part of the change that `serverItems` do not show yet, or nil when
    /// they show all of it.
    ///
    /// - Read or unread: a row counts once the poll has it in that state. A row
    ///   the poll leaves out has nothing to change any more.
    /// - Hide (archive, snooze): a row counts once the poll leaves it out.
    /// - Restore (undo): a row counts once the poll has it again.
    func unsettled(by serverItems: [InboxItem]) -> InboxChange? {
        switch self {
        case let .setReadAt(ids, readAt):
            let stale = Set(serverItems.lazy
                .filter { ids.contains($0.id) && ($0.readAt != nil) != (readAt != nil) }
                .map(\.id))
            return stale.isEmpty ? nil : .setReadAt(ids: stale, readAt: readAt)
        case let .hide(ids):
            let stale = Set(serverItems.lazy.map(\.id).filter { ids.contains($0) })
            return stale.isEmpty ? nil : .hide(ids: stale)
        case let .restore(restored):
            let present = Set(serverItems.map(\.id))
            let missing = restored.filter { !present.contains($0.id) }
            return missing.isEmpty ? nil : .restore(missing)
        }
    }

    /// The change without `removed`, or nil when nothing is left.
    func removing(_ removed: Set<InboxItem.ID>) -> InboxChange? {
        switch self {
        case let .setReadAt(ids, readAt):
            let kept = ids.subtracting(removed)
            return kept.isEmpty ? nil : .setReadAt(ids: kept, readAt: readAt)
        case let .hide(ids):
            let kept = ids.subtracting(removed)
            return kept.isEmpty ? nil : .hide(ids: kept)
        case let .restore(items):
            let kept = items.filter { !removed.contains($0.id) }
            return kept.isEmpty ? nil : .restore(kept)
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
/// A confirmed change stays on top of later polls until a poll shows it: the row is
/// read (or unread) in the payload, or gone after an archive or snooze. A poll that
/// was already on its way when Linear applied the change, or that Linear answered
/// before the change reached `inboxNotifications`, still carries the old state, and
/// does not revert the row. Each poll trims the change to the rows it does not show
/// yet. If polls still contradict a change `settlingTimeout` after Linear confirmed
/// it, the server wins: someone changed the row elsewhere since.
public struct InboxState: Equatable, Sendable {
    public typealias Token = Int

    /// How long a confirmed change can stay on top of polls that contradict it.
    public static let settlingTimeout: TimeInterval = 5 * 60

    public private(set) var serverItems: [InboxItem]
    public private(set) var pending: [PendingChange]
    /// Confirmed changes the polls do not show yet.
    private var settling: [SettlingChange] = []
    private var nextToken: Token = 1

    public struct PendingChange: Equatable, Sendable {
        public var token: Token
        public var change: InboxChange
    }

    private struct SettlingChange: Equatable, Sendable {
        var change: PendingChange
        var confirmedAt: Date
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

    /// Confirmed changes that polls have not shown yet.
    public var settlingChanges: [InboxChange] {
        settling.map(\.change.change)
    }

    /// Records an optimistic change and returns the token used to confirm or roll it back.
    public mutating func begin(_ change: InboxChange) -> Token {
        let token = nextToken
        nextToken += 1
        pending.append(PendingChange(token: token, change: change))
        return token
    }

    /// Linear accepted the change: keep it as part of the server state, and on top
    /// of polls until one shows it. It replaces older confirmed changes to the same
    /// rows, so a newer read or restore is not undone when an older one settles.
    public mutating func confirm(_ token: Token, at date: Date = Date()) {
        guard let index = pending.firstIndex(where: { $0.token == token }) else {
            return
        }
        let confirmed = pending.remove(at: index)
        serverItems = confirmed.change.apply(to: serverItems)
        let ids = confirmed.change.ids
        settling = settling.compactMap { entry in
            guard entry.change.token < token else {
                return entry
            }
            return entry.change.change.removing(ids).map { change in
                SettlingChange(
                    change: PendingChange(token: entry.change.token, change: change),
                    confirmedAt: entry.confirmedAt
                )
            }
        }
        settling.append(SettlingChange(change: confirmed, confirmedAt: date))
    }

    /// Linear rejected the change, or the request failed: drop it so the rows revert.
    public mutating func rollBack(_ token: Token) {
        pending.removeAll { $0.token == token }
    }

    /// Replaces the server rows with a fresh poll result. Pending changes stay on top,
    /// and so does each confirmed change, trimmed to the rows the poll does not show
    /// yet, until `settlingTimeout` has passed since Linear confirmed it.
    public mutating func replaceServerItems(_ items: [InboxItem], at date: Date = Date()) {
        serverItems = items
        settling = settling.compactMap { entry in
            guard date.timeIntervalSince(entry.confirmedAt) < Self.settlingTimeout,
                  let rest = entry.change.change.unsettled(by: items)
            else {
                return nil
            }
            return SettlingChange(
                change: PendingChange(token: entry.change.token, change: rest),
                confirmedAt: entry.confirmedAt
            )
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
