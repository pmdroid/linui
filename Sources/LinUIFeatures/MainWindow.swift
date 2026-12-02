import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

public struct MainWindow: View {
    /// The polled inbox. `AppInbox` owns, starts and tunes it, so closing the
    /// window doesn't stop polling.
    private let sync: InboxSync
    /// The workspace and person the sidebar names.
    let identity: SidebarIdentity
    /// Rows as shown: the latest poll with read, snooze, and archive changes on
    /// top. Shared with the menu bar through `AppInbox`.
    @State var controller: InboxController
    /// Reply drafts live as long as the window, so they survive switching
    /// notifications.
    @State var replies: ReplyComposer
    /// Issue details, loaded when a notification is selected and cached for
    /// the life of the window.
    @State var issues: IssueDetailStore
    /// Polls GitHub for the Reviews bucket. Nil shows the sample pull requests.
    @State var reviewSync: ReviewQueueSync?
    @Environment(ReviewSuggestionBadgeStore.self) private var reviewBadges: ReviewSuggestionBadgeStore?
    /// The account's rules, changed from the Muted bucket. Nil in previews.
    let rules: InboxRules?
    /// Mute rules offered from repeated archives. Nil in previews.
    let ruleSuggestions: MuteRuleSuggester?

    /// GitHub sign-in. Absent in previews.
    @Environment(GitHubConnection.self) var github: GitHubConnection?
    @Environment(AppInbox.self) var appInbox: AppInbox?
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.openURL) var openURL
    @AppStorage(InboxPreferences.autoMarkReadKey)
    private var autoMarkRead = InboxPreferences.autoMarkReadDefault

    @State var bucketID: InboxBucketID
    /// The open row: a notification id, or in Muted a `MutedEntry.ID`.
    @State var itemID: InboxItem.ID?
    /// The rows selected with it, for bulk actions. Only counts while its
    /// latest pick is `itemID`; see `MainWindow+Selection`.
    @State var picks = InboxMultiSelection()
    @State var filters = InboxFilters()
    @AppStorage var grouping: InboxGrouping
    @AppStorage var collapsedSections: String
    @State private var customSnooze: CustomSnoozeRequest?
    /// A notification's row that is not loaded yet; selected once a poll brings it.
    @State private var pendingReveal: InboxItem.ID?
    @State private var notificationOpenCount = 0
    /// Set while a bucket change made by `reveal(_:)` is applied, so the bucket
    /// change keeps that row selected instead of the bucket's first row.
    @State private var revealedID: InboxItem.ID?
    @State var reviewTab: ReviewTab = .reviewRequested
    @State var reviewRowID: ReviewRow.ID?
    /// Seen marks for the sample pull requests, which have no `reviewSync`.
    @State var sampleReviewSeen = ReviewSeenMarks()
    @State var mutedMode: MutedListMode = .byRule
    /// The rule the Muted bucket's Edit rule… opened.
    @State var editingRule: InboxRuleDraft?
    /// The column on top when the split view collapses into a stack (iPhone,
    /// iPad Slide Over). Opens on the notification list.
    @State var compactColumn = NavigationSplitViewColumn.content

    /// - Parameters:
    ///   - sync: the polled inbox. `AppInbox` starts and stops it; the window
    ///     only reads it and asks for refreshes.
    ///   - identity: the sidebar's workspace and person, from
    ///     `AuthSession.sidebarIdentity`.
    ///   - controller: the shared rows and actions from `AppInbox`, kept for
    ///     the life of the window. Nil builds one over `sync.actions`, for
    ///     previews.
    ///   - replies: kept for the life of the window; later values passed on
    ///     re-render are ignored, like any `@State` initial value. Nil uses
    ///     the sample composer, which sends nothing.
    ///   - issues: kept for the life of the window like `replies`. Nil serves
    ///     the sample workspace's issues.
    ///   - reviews: kept for the life of the window like `replies`. Nil shows
    ///     sample pull requests in the Reviews bucket.
    ///   - rules: the rules Show anyway and Edit rule… change. Nil (previews)
    ///     leaves those actions off.
    ///   - ruleSuggestions: the mute rule offers to show. Nil shows none.
    public init(
        sync: InboxSync,
        identity: SidebarIdentity,
        controller: InboxController? = nil,
        replies: ReplyComposer? = nil,
        issues: IssueDetailStore? = nil,
        reviews: ReviewQueueSync? = nil,
        rules: InboxRules? = nil,
        ruleSuggestions: MuteRuleSuggester? = nil,
        workspaceID: String = LinearAccount.sample.workspaceID
    ) {
        let controller = controller ?? InboxController(
            items: sync.items,
            actions: sync.actions,
            onConfirmed: { [weak sync] in sync?.refreshNow() }
        )
        _grouping = AppStorage(wrappedValue: .none, InboxGrouping.preferenceKey(workspaceID: workspaceID))
        _collapsedSections = AppStorage(
            wrappedValue: "",
            InboxGrouping.expansionKey(workspaceID: workspaceID)
        )
        self.sync = sync
        self.identity = identity
        _controller = State(initialValue: controller)
        _replies = State(initialValue: replies ?? .sample())
        _issues = State(initialValue: issues ?? IssueDetailStore(fetcher: SampleIssueFetcher()))
        _reviewSync = State(initialValue: reviews)
        self.rules = rules
        self.ruleSuggestions = ruleSuggestions
        let outline = controller.outline
        let initialBucket = outline.projects.first?.id ?? .all
        _bucketID = State(initialValue: initialBucket)
        _itemID = State(initialValue: outline.bucket(id: initialBucket)?.items.first?.id)
    }

    /// The body is split into small, separately typed pieces: as one modifier chain
    /// it was too large for the type checker to finish in time.
    public var body: some View {
        ruleOfferChrome(
            agentChrome(ruleEditing(reviewTracking(deepLinks(selectionTracking(actionChrome(splitView))))))
        )
        .task {
            let issues = issues
            reviewBadges?.windowIssueDetails = { id in issues.cachedDetail(id: id) }
        }
        .modifier(CompactSplitTracking(
            itemID: $itemID,
            compactColumn: $compactColumn,
            firstItem: { firstItem(in: bucketID) }
        ))
        .focusedSceneValue(\.inboxSync, sync)
        .background(LinUITheme.window)
        .macWindowMinimumSize()
    }

    private var splitView: some View {
        let outline: InboxOutline = controller.outline
        return NavigationSplitView(preferredCompactColumn: $compactColumn) {
            SidebarView(
                identity: identity,
                outline: outline,
                status: sync.status,
                reviewsUnreadCount: reviewQueue.unreadCount,
                mutedCount: mutedInbox.count,
                lastFailure: controller.lastFailure,
                onRefresh: { sync.refreshNow() },
                onShowFailure: { controller.showLastFailure() },
                projectControls: projectControls,
                bucketID: $bucketID.showing(.content, in: $compactColumn)
            )
        } content: {
            contentView(outline)
        } detail: {
            detailColumn
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    var detailView: some View {
        if bucketID == .reviews {
            ReviewPaneView(row: selectedReviewRow)
        } else if bucketID == .muted {
            detailToolbar(mutedDetail)
        } else {
            detailToolbar(IssueDetailView(
                item: selectedItem,
                store: issues,
                replies: replies
            ).id(notificationOpenCount))
        }
    }

    /// Read, snooze and archive for the open row.
    private func actionToolbar(_ content: some View) -> some View {
        content.toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                InboxToolbarButtons(selection: selectedItem, selectedItems: selectedItems, handlers: handlers)
            }
        }
    }

    /// The Mac shows the row actions in the window toolbar.
    private func windowToolbar(_ content: some View) -> some View {
        #if os(macOS)
            actionToolbar(content)
        #else
            content
        #endif
    }

    /// iOS shows them in the detail column's navigation bar, which an
    /// iPhone stack shows together with the open row.
    private func detailToolbar(_ content: some View) -> some View {
        #if os(iOS)
            actionToolbar(content)
        #else
            content
        #endif
    }

    /// Toolbar, undo and error banners, the custom snooze sheet, and menu commands.
    private func actionChrome(_ content: some View) -> some View {
        windowToolbar(content)
            .overlay(alignment: .bottom) {
                banners
            }
            .sheet(item: $customSnooze) { (request: CustomSnoozeRequest) in
                customSnoozeSheet(for: request)
            }
            .focusedSceneValue(\.inboxActions, focusedActions)
            .task(id: controller.failure?.id) {
                await dismissFailureLater()
            }
    }

    private var banners: some View {
        InboxBanners(
            undo: controller.undoableArchive,
            failure: controller.failure,
            onUndo: { _ = controller.undoArchive() },
            onDismissFailure: { controller.dismissFailure() }
        )
    }

    private func customSnoozeSheet(for request: CustomSnoozeRequest) -> some View {
        CustomSnoozeSheet(
            request: request,
            onSnooze: { (date: Date) in
                customSnooze = nil
                snooze(request.id, until: date)
            },
            onCancel: { customSnooze = nil }
        )
    }

    /// Bucket and filter changes move the selection; opening a row can mark it read.
    private func selectionTracking(_ content: some View) -> some View {
        content
            .onChange(of: bucketID) { (_: InboxBucketID, newBucket: InboxBucketID) in
                if let revealed: InboxItem.ID = revealedID {
                    revealedID = nil
                    itemID = revealed
                    return
                }
                itemID = firstItem(in: newBucket)
            }
            .onChange(of: filters) { (_: InboxFilters, _: InboxFilters) in
                keepSelectionVisible()
            }
            .onChange(of: itemID) { (_: InboxItem.ID?, newID: InboxItem.ID?) in
                // Runs inside the List's NSTableView selection callback, so
                // both only change the inbox on the next main-actor turn.
                // Picking rows for a bulk action doesn't read them.
                if selectedIDs.count <= 1 {
                    _ = controller.didOpen(id: newID, autoMarkRead: autoMarkRead)
                }
                Task { openMutedReview(newID) }
            }
    }

    /// Opens the row a `linui://inbox/<id>` link points at: a notification
    /// banner or a click in the menu bar popover. `AppInbox` feeds polls to
    /// the controller and to local notifications.
    private func deepLinks(_ content: some View) -> some View {
        content
            .onChange(of: controller.outline) { (_: InboxOutline, _: InboxOutline) in
                if let pending: InboxItem.ID = pendingReveal {
                    reveal(pending)
                }
            }
            .onOpenURL { (url: URL) in
                if case let .item(id)? = InboxDeepLink.target(from: url) {
                    reveal(id)
                }
            }
    }

    /// Selects a notification's row in its own bucket. A row the window has
    /// not loaded yet, as when the banner click opened the window, waits for a poll.
    private func reveal(_ id: InboxItem.ID) {
        guard var bucket: InboxBucketID = controller.outline.bucketID(containing: id) else {
            pendingReveal = id
            return
        }
        // The Reviews bucket lists GitHub pull requests, not Linear rows, so a
        // pull-request notification opens in All.
        if bucket == .reviews {
            bucket = .all
        }
        pendingReveal = nil
        if bucket != bucketID {
            revealedID = id
            bucketID = bucket
        }
        if grouping != .none, let section = inboxSections(bucket).first(where: { section in
            section.rows.contains { $0.id == id }
        }) {
            sectionExpansion(section.id).wrappedValue = true
        }
        notificationOpenCount += 1
        itemID = id
    }

    /// True while the split view is collapsed into a stack (iPhone).
    var isCompact: Bool {
        #if os(iOS)
            horizontalSizeClass == .compact
        #else
            false
        #endif
    }

    /// Columns open the first row of an inbox; a stack opens none, so it
    /// stays on the list.
    private func firstItem(in bucket: InboxBucketID) -> InboxItem.ID? {
        if isCompact {
            return nil
        }
        return bucket == .muted ? firstMutedEntry : listedItems(in: bucket).first?.id
    }

    /// A filter change can hide the open row. Stay near it instead of jumping to the top.
    private func keepSelectionVisible() {
        guard bucketID != .reviews else {
            return
        }
        if bucketID == .muted {
            if let itemID, !listOrder.contains(itemID) {
                self.itemID = listOrder.first
            }
            return
        }
        let items = controller.outline.bucket(id: bucketID)?.items ?? []
        itemID = InboxSelection.reconcile(
            itemID,
            visible: grouping == .none ? filteredItems(in: bucketID) : listedItems(in: bucketID),
            previous: items
        )
    }

    /// The All/Unread choice of the bucket on screen. Each bucket keeps its own.
    var filterBinding: Binding<InboxFilter> {
        Binding(
            get: { filters[bucketID] },
            set: { filters[bucketID] = $0 }
        )
    }

    /// Hides an error banner after 8 seconds unless a newer error replaced it.
    private func dismissFailureLater() async {
        guard let shown: UUID = controller.failure?.id else {
            return
        }
        try? await Task.sleep(for: .seconds(8))
        guard let current: UUID = controller.failure?.id, current == shown else {
            return
        }
        // The sidebar keeps showing it until the user dismisses it.
        controller.hideFailureBanner()
    }

    var handlers: InboxActionHandlers {
        InboxActionHandlers(
            toggleRead: { id in _ = controller.toggleRead(id: id) },
            snooze: { id, preset in
                snooze(id, until: preset.date(from: Date()))
            },
            snoozeCustom: { id in
                guard let item = controller.item(id: id) else {
                    return
                }
                customSnooze = CustomSnoozeRequest(id: id, title: item.title)
            },
            archive: { id in
                moveSelection(awayFrom: [id])
                controller.archive(id: id)
            },
            archiveAllForIssue: { id in
                guard let issueID = controller.item(id: id)?.issueID else {
                    return
                }
                let ids = controller.items.filter { $0.issueID == issueID }.map(\.id)
                moveSelection(awayFrom: Set(ids))
                controller.archiveAllForIssue(of: id)
            },
            setRead: { ids, read in _ = controller.setRead(read, ids: ids) },
            archiveSelection: { ids in archiveSelection(ids) }
        )
    }

    private var focusedActions: InboxFocusedActions {
        // While the custom snooze sheet is open, menu shortcuts must not act on the row behind it.
        InboxFocusedActions(
            selection: customSnooze == nil ? selectedItem : nil,
            selectedItems: customSnooze == nil ? selectedItems : [],
            handlers: handlers,
            canUndoArchive: customSnooze == nil && controller.undoableArchive != nil,
            undoArchive: { _ = controller.undoArchive() }
        )
    }

    private func snooze(_ id: InboxItem.ID, until date: Date) {
        if date > Date() {
            moveSelection(awayFrom: [id])
        }
        controller.snooze(id: id, until: date)
    }

    /// Selects the next row before the current one leaves the list.
    func moveSelection(awayFrom removed: Set<InboxItem.ID>) {
        if bucketID == .muted {
            if grouping == .none, filters[.muted] == .all {
                itemID = mutedInbox.next(after: itemID, mode: mutedMode, removing: removed)
            } else {
                let remaining = listOrder.filter { !removed.contains($0) }
                itemID = remaining.contains(itemID ?? "") ? itemID : remaining.first
            }
            return
        }
        itemID = InboxSelection.next(after: itemID, in: listedItems(in: bucketID), removing: removed)
    }

    var selectedItem: InboxItem? {
        guard let itemID else {
            return nil
        }
        return controller.item(id: itemID)
    }

    /// With Unread on, the open row stays listed after it is marked read, so opening it
    /// does not make it jump away.
    func visibleItems(in bucket: InboxBucketID) -> [InboxItem] {
        let items = controller.outline.bucket(id: bucket)?.items ?? []
        let visible = filters[bucket].apply(to: items)
        guard let itemID, !visible.contains(where: { $0.id == itemID }),
              let open = items.first(where: { $0.id == itemID })
        else {
            return visible
        }
        return items.filter { row in row.id == open.id || visible.contains { $0.id == row.id } }
    }
}

#Preview("Main window") {
    MainWindow(sync: .sample(), identity: .sample)
}
