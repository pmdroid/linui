import Foundation
import LinUICore

/// Picking, confirming and dismissing suggestions. Every write goes through
/// `confirm()`; nothing in here runs because the agent answered.
public extension TriageCoordinator {
    /// The user picked `action` on a row's suggestion. Writes only ask for
    /// confirmation; a reply fills the composer; links open.
    @discardableResult
    func choose(
        _ action: TriageAction,
        for itemID: String,
        replies: ReplyComposer,
        open: (URL) -> Void
    ) -> TriageStep {
        guard let item = inbox.item(id: itemID) else {
            return .unavailable
        }
        let context = TriageRequest(item: item, issue: item.issueID.flatMap(cachedIssue), viewerID: viewerID)
        switch action {
        case let .reply(draft):
            guard let target = item.replyTarget else {
                return .unavailable
            }
            replies.setDraft(Self.merged(replies.draft(for: target), with: draft), for: target)
            return .filledReply(target)
        case .openPullRequest, .openIssue:
            guard let url = action == .openIssue ? context.issueURL : context.pullRequestURL else {
                return .unavailable
            }
            open(url)
            return .opened(url)
        case .archive, .snooze, .markRead, .assignToMe:
            guard action.kind != .assign || context.allows(.assign) else {
                return .unavailable
            }
            let confirmation = Self.confirmation(for: action, item: item)
            self.confirmation = confirmation
            return .needsConfirmation(confirmation)
        }
    }

    /// The user said no: nothing changes.
    func cancelConfirmation() {
        confirmation = nil
    }

    /// The user said yes: applies the picked write through the inbox's own
    /// calls (archive, snooze, mark read) or the assigner. Pass the
    /// confirmation the dialog showed; a dialog can clear `confirmation`
    /// before its button action runs.
    @discardableResult
    func confirm(_ picked: TriageConfirmation? = nil) -> Task<Void, Never>? {
        guard let confirmation = picked ?? confirmation else {
            return nil
        }
        self.confirmation = nil
        let id = confirmation.itemID
        guard let item = inbox.item(id: id) else {
            return nil
        }
        if records[id]?.suggestion?.priority == .ignore {
            // Learning only: a rule is offered, never added.
            ruleSuggestions?.record([item], as: .ignored)
        }
        consume(confirmation.action, on: id)
        switch confirmation.action {
        case .archive:
            return inbox.archive(id: id)
        case let .snooze(preset):
            return inbox.snooze(id: id, preset: preset)
        case .markRead:
            return inbox.setRead(true, id: id)
        case .assignToMe:
            return assign(item)
        case .reply, .openPullRequest, .openIssue:
            return nil
        }
    }

    /// Hides the row's suggestion. The same revision isn't triaged again.
    func dismiss(_ itemID: String) {
        let revision = inbox.item(id: itemID)?.revision ?? records[itemID]?.revision ?? now()
        records[itemID] = TriageRecord(revision: revision, suggestion: nil)
        unavailable[itemID] = nil
        if confirmation?.itemID == itemID {
            confirmation = nil
        }
        save()
    }

    /// Whether the row's suggestion gets a Hide similar… chip: the agent
    /// marked it Ignore, and a rule can name rows like it.
    func canHideSimilar(_ itemID: String) -> Bool {
        guard suggestion(for: itemID)?.priority == .ignore, let ruleSuggestions,
              let item = inbox.item(id: itemID)
        else {
            return false
        }
        return ruleSuggestions.canPropose(for: item)
    }

    /// Hide similar…: offers a mute rule for rows like this one. The rule is
    /// added only if the user accepts the offer.
    @discardableResult
    func proposeHidingSimilar(_ itemID: String) -> MuteRuleOffer? {
        guard let item = inbox.item(id: itemID) else {
            return nil
        }
        return ruleSuggestions?.propose(for: item)
    }

    func dismissNotice() {
        notice = nil
    }

    private func assign(_ item: InboxItem) -> Task<Void, Never>? {
        guard let assigner, let issueID = item.issueID, let viewerID else {
            notice = "Couldn’t assign \(item.issueIdentifier ?? "the issue"): you’re not signed in to Linear."
            return nil
        }
        let name = item.issueIdentifier ?? "“\(item.title)”"
        return Task {
            do {
                try await assigner.assign(issueID: issueID, toUserID: viewerID)
                notice = "Assigned \(name) to you."
            } catch {
                notice = "Couldn’t assign \(name). \(Self.message(for: error))"
            }
        }
    }

    /// Drops an applied action from the suggestion; with nothing left, the suggestion goes.
    private func consume(_ action: TriageAction, on id: String) {
        guard var record = records[id], var suggestion = record.suggestion else {
            return
        }
        suggestion.actions.removeAll { $0.kind == action.kind }
        record.suggestion = suggestion.actions.isEmpty ? nil : suggestion
        records[id] = record
        save()
    }

    private static func merged(_ existing: String, with draft: String) -> String {
        let current = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.isEmpty {
            return draft
        }
        return current.contains(draft) ? existing : current + "\n\n" + draft
    }

    private static func confirmation(for action: TriageAction, item: InboxItem) -> TriageConfirmation {
        let name = "“\(item.title)”"
        func ask(_ title: String, _ message: String, _ button: String) -> TriageConfirmation {
            TriageConfirmation(
                id: UUID(),
                itemID: item.id,
                action: action,
                title: title,
                message: message,
                confirmTitle: button
            )
        }
        switch action {
        case .archive:
            return ask(
                "Archive \(name)?",
                "The notification moves to Linear’s archive. You can undo it for a few seconds.",
                "Archive"
            )
        case let .snooze(preset):
            return ask("Snooze \(name)?", "It comes back \(Self.snoozeEnd(preset)).", "Snooze")
        case .markRead:
            return ask("Mark \(name) as read?", "Linear marks the notification read.", "Mark Read")
        case .assignToMe:
            let issue = item.issueIdentifier ?? "this issue"
            return ask("Assign \(issue) to you?", "Linear makes you the issue’s assignee.", "Assign")
        case .reply, .openPullRequest, .openIssue:
            return ask(action.title, "", action.title)
        }
    }

    private static func snoozeEnd(_ preset: SnoozePreset) -> String {
        switch preset {
        case .oneHour: "in an hour"
        case .tomorrow: "tomorrow at \(SnoozePreset.morningHour):00"
        case .nextWeek: "next Monday at \(SnoozePreset.morningHour):00"
        }
    }
}
