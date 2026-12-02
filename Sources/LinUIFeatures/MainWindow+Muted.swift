import LinUICore
import SwiftUI

/// The Muted bucket's part of the main window: what the mute rules hide,
/// from the Linear inbox and from the Reviews bucket, and the actions that
/// bring rows back.
///
/// The Muted list shares `itemID` with the other lists. A Linear row's id is
/// its notification id, so the toolbar, menu commands and auto-mark-read
/// work on it as anywhere else. Selecting several Linear rows enables the
/// same bulk actions as the inbox list.
extension MainWindow {
    /// The Reviews bucket split by the rules: what Reviews lists, and what
    /// Muted lists.
    var filteredReviews: ReviewQueueFilterResult {
        if let reviewSync {
            return ReviewQueueFilterResult(
                visible: reviewSync.queue,
                muted: reviewSync.mutedRows,
                mutedBy: reviewSync.mutedRuleIDs
            )
        }
        let sample: ReviewQueue = SampleWorkspace.reviewQueue(seen: sampleReviewSeen)
        return InboxRuleEngine.filter(sample, rules: controller.rules, exceptions: controller.exceptions)
    }

    var mutedInbox: MutedInbox {
        let reviews: ReviewQueueFilterResult = filteredReviews
        return MutedInbox(
            notifications: controller.outline.muted.items,
            notificationRules: controller.ruleOutcome.muted,
            reviews: reviews.muted,
            reviewRules: reviews.mutedBy,
            rules: controller.rules
        )
    }

    var firstMutedEntry: MutedEntry.ID? {
        listOrder.first
    }

    var mutedList: some View {
        MutedListView(
            muted: mutedInbox,
            mode: $mutedMode,
            selection: selectionBinding,
            openID: itemID,
            actions: mutedActions,
            grouping: $grouping,
            filter: filterBinding,
            sections: mutedSections,
            presentation: sectionPresentation,
            onMarkRead: markMutedRead
        )
    }

    func markMutedRead(_ entries: [MutedEntry]) {
        let unread = entries.filter(\.isUnread)
        _ = controller.markRead(ids: unread.compactMap { $0.notification?.id })
        markReviewsRead(unread.compactMap(\.review))
    }

    var mutedDetail: some View {
        let muted: MutedInbox = mutedInbox
        return MutedDetailView(
            entry: itemID.flatMap { muted.entry(id: $0) },
            rule: itemID.flatMap { muted.rule(for: $0) },
            actions: mutedActions,
            issues: issues,
            replies: replies
        )
    }

    var mutedActions: MutedActions {
        MutedActions(
            showAnyway: { (id: MutedEntry.ID) in
                moveSelection(awayFrom: [id])
                rules?.showAnyway(id: id)
            },
            turnOffRule: { (ruleID: InboxRule.ID) in
                let hidden: [MutedEntry.ID] = mutedInbox.entries.filter { $0.ruleID == ruleID }.map(\.id)
                moveSelection(awayFrom: Set(hidden))
                rules?.setEnabled(false, id: ruleID)
            },
            editRule: { (ruleID: InboxRule.ID) in
                if let rule: InboxRule = rules?.rule(id: ruleID) {
                    editingRule = InboxRuleDraft(rule: rule, isNew: false)
                }
            },
            inbox: handlers,
            canChangeRules: rules != nil
        )
    }

    /// A muted review row counts as seen when it is opened, like in Reviews.
    func openMutedReview(_ id: MutedEntry.ID?) {
        guard bucketID == .muted, let id, mutedInbox.entry(id: id)?.review != nil else {
            return
        }
        openReview(id)
    }

    /// The rule editor sheet behind Edit rule…, in the window itself, so the
    /// rule can be changed without leaving the muted row.
    func ruleEditing(_ content: some View) -> some View {
        content.sheet(item: $editingRule) { (draft: InboxRuleDraft) in
            InboxRuleEditor(
                draft: draft,
                catalog: InboxRuleCatalog(items: controller.items, including: draft.rule),
                onSave: { (rule: InboxRule, isNew: Bool) in
                    if isNew {
                        rules?.add(rule)
                    } else {
                        rules?.update(rule)
                    }
                }
            )
        }
    }
}
