import Foundation
import Observation

/// Runs inbox actions optimistically: the rows change at once, the Linear call runs in
/// the background, and a failed call puts the rows back and reports a failure.
///
/// The inbox rules run on every change. Muted rows stay in `items`, so actions and
/// links still find them, but not in `visibleItems` or in the outline's All,
/// project, Reviews and Other buckets, which feed every list, unread badge and the
/// menu bar. They are in the outline's Muted bucket instead. Rows an archive rule
/// matches are archived in Linear once, with the usual undo. Rows a `.silence` rule
/// mutes (a muted project) are in `visibleItems` but not in `attentionItems`.
@MainActor
@Observable
public final class InboxController {
    public private(set) var state: InboxState {
        didSet {
            refreshVisibleRows()
        }
    }

    /// Sidebar buckets and their unread counts, recomputed on every change.
    /// Rows a mute rule hides are only in `outline.muted`.
    public private(set) var outline: InboxOutline
    /// The rules in the order they apply.
    public private(set) var rules: [InboxRule]
    /// Rows shown anyway: no rule applies to them (`InboxRules.exceptions`).
    public private(set) var exceptions: Set<String>
    /// Which rows the rules hide, and which rule hid each.
    public private(set) var ruleOutcome: InboxRuleOutcome
    /// The failure the error banner shows. The banner hides it after a while.
    public private(set) var failure: InboxActionFailure?
    /// The most recent failure, kept after the banner hides it so the sidebar
    /// and the menu bar can still show it. Cleared when the user dismisses it.
    public private(set) var lastFailure: InboxActionFailure?

    public var undoableArchive: ArchiveUndo? {
        openArchive?.undo
    }

    public let undoWindow: Duration
    private let actions: any InboxActionPerforming
    private let now: @Sendable () -> Date
    private let onConfirmed: @MainActor () -> Void
    @ObservationIgnored private var undoExpiry: Task<Void, Never>?
    private var openArchive: OpenArchive?
    /// Rows an archive rule already sent to Linear. They are not sent again,
    /// so undoing the archive keeps the row.
    @ObservationIgnored private var archivedByRule: Set<InboxItem.ID> = []
    /// Told about archives the user starts (`archive`, `archiveAllForIssue`),
    /// not about rule archives. `MuteRuleSuggester` learns from them.
    @ObservationIgnored public var onUserArchive: (@MainActor ([InboxItem]) -> Void)?
    /// Told when archived rows come back: undone, or the archive failed.
    @ObservationIgnored public var onArchiveReverted: (@MainActor ([InboxItem.ID]) -> Void)?

    private struct OpenArchive {
        var undo: ArchiveUndo
        /// Resolves to the archived notification ids, or `nil` if the archive failed.
        var request: Task<[String]?, Never>
    }

    public init(
        items: [InboxItem],
        actions: any InboxActionPerforming,
        rules: [InboxRule] = [],
        exceptions: Set<String> = [],
        undoWindow: Duration = .seconds(5),
        now: @escaping @Sendable () -> Date = { Date() },
        onConfirmed: @escaping @MainActor () -> Void = {}
    ) {
        let state = InboxState(items: items)
        self.state = state
        self.rules = rules
        self.exceptions = exceptions
        let outcome = InboxRuleEngine.evaluate(state.items, rules: rules, exceptions: exceptions, now: now())
        ruleOutcome = outcome
        outline = Self.outline(state.items, outcome: outcome)
        self.actions = actions
        self.undoWindow = undoWindow
        self.now = now
        self.onConfirmed = onConfirmed
    }

    /// Every row, including the ones the rules hide.
    public var items: [InboxItem] {
        state.items
    }

    /// The rows the rules leave visible: what the lists, the menu bar and the
    /// unread counts show.
    public var visibleItems: [InboxItem] {
        Self.visible(state.items, outcome: ruleOutcome)
    }

    /// The visible rows that ask for attention: `visibleItems` without the
    /// silenced ones (muted projects). The menu bar and its badge list these.
    public var attentionItems: [InboxItem] {
        let silenced = ruleOutcome.silenced
        return silenced.isEmpty ? visibleItems : visibleItems.filter { silenced[$0.id] == nil }
    }

    public func item(id: InboxItem.ID) -> InboxItem? {
        state.item(id: id)
    }

    /// Takes a fresh poll result. Changes still in flight, and confirmed changes
    /// the poll does not show yet, stay applied on top of it.
    public func applyPoll(_ items: [InboxItem]) {
        state.replaceServerItems(items, at: now())
        applyArchiveRules()
    }

    /// Applies edited rules and exceptions at once: muted rows move to Muted,
    /// rows a rule no longer matches, or that are shown anyway, come back.
    public func setRules(_ rules: [InboxRule], exceptions: Set<String> = []) {
        guard rules != self.rules || exceptions != self.exceptions else {
            return
        }
        self.rules = rules
        self.exceptions = exceptions
        refreshVisibleRows()
        applyArchiveRules()
    }

    private func refreshVisibleRows() {
        ruleOutcome = InboxRuleEngine.evaluate(state.items, rules: rules, exceptions: exceptions, now: now())
        outline = Self.outline(state.items, outcome: ruleOutcome)
    }

    private static func outline(_ items: [InboxItem], outcome: InboxRuleOutcome) -> InboxOutline {
        let muted = outcome.muted.isEmpty ? [] : items.filter { outcome.muted[$0.id] != nil }
        return InboxOrganizer.outline(for: items, muted: muted, silenced: Set(outcome.silenced.keys))
    }

    /// Muted rows are filtered here. Rows an archive rule matches leave
    /// through the archive itself, so an undo or a failed archive shows them again.
    private static func visible(_ items: [InboxItem], outcome: InboxRuleOutcome) -> [InboxItem] {
        outcome.muted.isEmpty ? items : items.filter { outcome.muted[$0.id] == nil }
    }

    /// Archives rows an archive rule matches and that no rule archived
    /// before, in one undoable batch.
    private func applyArchiveRules() {
        let ids = Set(ruleOutcome.archived.keys).subtracting(archivedByRule)
        guard !ids.isEmpty else {
            return
        }
        archivedByRule.formUnion(ids)
        let rows = state.items.filter { ids.contains($0.id) }
        let names = Set(rows.compactMap { ruleOutcome.archived[$0.id] }).compactMap { id in
            rules.first { $0.id == id }?.name
        }
        let by = names.count == 1 ? "Rule “\(names[0])”" : "Inbox rules"
        let what = rows.count == 1 ? "“\(rows[0].title)”" : "\(rows.count) notifications"
        let rowIDs = rows.map(\.id)
        let actions = actions
        runArchive(
            items: rows,
            message: "\(by) archived \(what)",
            failureAction: "archive \(what) (\(by))"
        ) {
            try await actions.archive(notificationIDs: rowIDs)
        }
    }

    /// The user dismissed the failure: the banner and `lastFailure` go.
    public func dismissFailure() {
        failure = nil
        lastFailure = nil
    }

    /// Hides the error banner but keeps `lastFailure`, for the banner's timeout.
    public func hideFailureBanner() {
        failure = nil
    }

    /// Shows `lastFailure` in the banner again.
    public func showLastFailure() {
        failure = lastFailure
    }

    /// Reports a failed Linear call made outside the controller, for example
    /// a notification's Mark read on a row the inbox does not list.
    public func reportFailure(_ action: String, _ error: any Error) {
        report(action, error)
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
                state.confirm(token, at: now())
                onConfirmed()
            } catch {
                state.rollBack(token)
                report(read ? "mark “\(item.title)” as read" : "mark “\(item.title)” as unread", error)
            }
        }
    }

    /// Marks every listed unread row read in one change, for the menu bar's
    /// and the list's "Mark all read". Rows that are already read are skipped.
    @discardableResult
    public func markRead(ids: [InboxItem.ID]) -> Task<Void, Never>? {
        setRead(true, ids: ids)
    }

    /// Marks the listed rows read or unread in one change and one batched
    /// request, for a multi-selection. Rows already in that state, unknown
    /// rows and repeats are skipped. A failure puts every row back.
    @discardableResult
    public func setRead(_ read: Bool, ids: [InboxItem.ID]) -> Task<Void, Never>? {
        var seen = Set<InboxItem.ID>()
        let changing = ids.filter { id in
            state.item(id: id)?.isUnread == read && seen.insert(id).inserted
        }
        guard !changing.isEmpty else {
            return nil
        }
        let token = state.begin(.setReadAt(ids: seen, readAt: read ? now() : nil))
        let actions = actions
        return Task {
            do {
                if read {
                    try await actions.markRead(notificationIDs: changing)
                } else {
                    try await actions.markUnread(notificationIDs: changing)
                }
                state.confirm(token, at: now())
                onConfirmed()
            } catch {
                state.rollBack(token)
                let what = changing.count == 1 ? "1 notification" : "\(changing.count) notifications"
                report("mark \(what) as \(read ? "read" : "unread")", error)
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
    ///
    /// A row opens when a List's selection changes, which AppKit reports from
    /// inside an NSTableView delegate callback. Changing the rows or the
    /// sidebar counts there is a reentrant table update, so nothing changes
    /// before this returns: the row is marked read on the main actor's next
    /// turn. The returned task finishes when Linear has answered.
    @discardableResult
    public func didOpen(id: InboxItem.ID?, autoMarkRead: Bool) -> Task<Void, Never>? {
        guard autoMarkRead, let id else {
            return nil
        }
        return Task { [weak self] in
            await self?.setRead(true, id: id)?.value
        }
    }

    // MARK: Snooze

    @discardableResult
    public func snooze(id: InboxItem.ID, until: Date) -> Task<Void, Never>? {
        guard let item = state.item(id: id) else {
            return nil
        }
        guard SnoozePreset.validCustomDate(until, now: now()) != nil else {
            // A choice to correct, not a failed call: nothing to keep after the banner.
            failure = InboxActionFailure(id: UUID(), message: "Pick a snooze time in the future.")
            return nil
        }
        let token = state.begin(.hide(ids: [id]))
        let actions = actions
        return Task {
            do {
                try await actions.snooze(notificationID: id, until: until)
                state.confirm(token, at: now())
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
        onUserArchive?([item])
        let actions = actions
        return runArchive(
            items: [item],
            message: "Archived “\(item.title)”",
            failureAction: "archive “\(item.title)”"
        ) {
            try await actions.archive(notificationID: id)
        }
    }

    /// Archives the listed rows in one change, with one undo for all of them:
    /// "Archived N notifications". One row archives like `archive(id:)`.
    @discardableResult
    public func archive(ids: [InboxItem.ID]) -> Task<Void, Never>? {
        var seen = Set<InboxItem.ID>()
        let rows = ids.compactMap { id in seen.insert(id).inserted ? state.item(id: id) : nil }
        guard rows.count > 1 else {
            return rows.first.flatMap { archive(id: $0.id) }
        }
        onUserArchive?(rows)
        let rowIDs = rows.map(\.id)
        let actions = actions
        return runArchive(
            items: rows,
            message: "Archived \(rows.count) notifications",
            failureAction: "archive \(rows.count) notifications"
        ) {
            try await actions.archive(notificationIDs: rowIDs)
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
        onUserArchive?(rows)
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
        onArchiveReverted?(fallbackIDs)
        return Task {
            guard let archived = await open.request.value else {
                // The archive itself failed and its rows are already back.
                state.rollBack(token)
                return
            }
            do {
                try await actions.unarchive(notificationIDs: archived.isEmpty ? fallbackIDs : archived)
                state.confirm(token, at: now())
                onConfirmed()
            } catch {
                state.rollBack(token)
                report("undo the archive", error)
            }
        }
    }

    @discardableResult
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
                state.confirm(token, at: now())
                onConfirmed()
                return archived
            } catch {
                state.rollBack(token)
                onArchiveReverted?(rows.map(\.id))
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
        let failure = InboxActionFailure(id: UUID(), message: "Couldn’t \(action). \(reason)")
        self.failure = failure
        lastFailure = failure
    }
}
