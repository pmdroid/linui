import GitHubAPI
import LinUICore
import SwiftUI

public struct MainWindow: View {
    /// The polled inbox. `AppInbox` owns, starts and tunes it, so closing the
    /// window doesn't stop polling.
    private let sync: InboxSync
    /// Rows as shown: the latest poll with read, snooze, and archive changes on
    /// top. Shared with the menu bar through `AppInbox`.
    @State private var controller: InboxController
    /// Reply drafts live as long as the window, so they survive switching
    /// notifications.
    @State private var replies: ReplyComposer
    /// Issue details, loaded when a notification is selected and cached for
    /// the life of the window.
    @State private var issues: IssueDetailStore
    /// Polls GitHub for the Reviews bucket. Nil shows the sample pull requests.
    @State private var reviewSync: ReviewQueueSync?

    /// GitHub sign-in. Absent in previews.
    @Environment(GitHubConnection.self) private var github: GitHubConnection?
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @AppStorage(InboxPreferences.autoMarkReadKey)
    private var autoMarkRead = InboxPreferences.autoMarkReadDefault

    @State private var bucketID: InboxBucketID
    @State private var itemID: InboxItem.ID?
    @State private var filters = InboxFilters()
    @State private var customSnooze: CustomSnoozeRequest?
    /// A notification's row that is not loaded yet; selected once a poll brings it.
    @State private var pendingReveal: InboxItem.ID?
    /// Set while a bucket change made by `reveal(_:)` is applied, so the bucket
    /// change keeps that row selected instead of the bucket's first row.
    @State private var revealedID: InboxItem.ID?
    @State private var reviewTab: ReviewTab = .reviewRequested
    @State private var reviewRowID: ReviewRow.ID?
    /// Seen marks for the sample pull requests, which have no `reviewSync`.
    @State private var sampleReviewSeen = ReviewSeenMarks()
    /// The column on top when the split view collapses into a stack (iPhone,
    /// iPad Slide Over). Opens on the notification list.
    @State private var compactColumn = NavigationSplitViewColumn.content

    /// - Parameters:
    ///   - sync: the polled inbox. `AppInbox` starts and stops it; the window
    ///     only reads it and asks for refreshes.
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
    public init(
        sync: InboxSync,
        controller: InboxController? = nil,
        replies: ReplyComposer? = nil,
        issues: IssueDetailStore? = nil,
        reviews: ReviewQueueSync? = nil
    ) {
        let controller = controller ?? InboxController(
            items: sync.items,
            actions: sync.actions,
            onConfirmed: { [weak sync] in sync?.refreshNow() }
        )
        self.sync = sync
        _controller = State(initialValue: controller)
        _replies = State(initialValue: replies ?? .sample())
        _issues = State(initialValue: issues ?? IssueDetailStore(fetcher: SampleIssueFetcher()))
        _reviewSync = State(initialValue: reviews)
        let outline = controller.outline
        let initialBucket = outline.projects.first?.id ?? .all
        _bucketID = State(initialValue: initialBucket)
        _itemID = State(initialValue: outline.bucket(id: initialBucket)?.items.first?.id)
    }

    /// The body is split into small, separately typed pieces: as one modifier chain
    /// it was too large for the type checker to finish in time.
    public var body: some View {
        reviewTracking(deepLinks(selectionTracking(actionChrome(splitView))))
            .modifier(CompactSplitTracking(
                itemID: $itemID,
                compactColumn: $compactColumn,
                firstItem: { firstItem(in: bucketID) }
            ))
            .focusedSceneValue(\.inboxSync, sync)
            .preferredColorScheme(.dark)
            .background(LinUITheme.window)
            .macWindowMinimumSize()
    }

    private var splitView: some View {
        let outline: InboxOutline = controller.outline
        return NavigationSplitView(preferredCompactColumn: $compactColumn) {
            SidebarView(
                outline: outline,
                status: sync.status,
                reviewsUnreadCount: reviewQueue.unreadCount,
                onRefresh: { sync.refreshNow() },
                bucketID: $bucketID.showing(.content, in: $compactColumn)
            )
        } content: {
            contentView(outline)
        } detail: {
            detailView
        }
        .navigationSplitViewStyle(.balanced)
    }

    /// The Reviews bucket lists GitHub pull requests; every other bucket lists
    /// Linear notifications.
    @ViewBuilder
    private func contentView(_ outline: InboxOutline) -> some View {
        if bucketID == .reviews {
            ReviewsListView(
                queue: reviewQueue,
                status: reviewSync?.status,
                tab: $reviewTab,
                rowID: $reviewRowID.showingSelection(.detail, in: $compactColumn)
            )
        } else {
            InboxListView(
                bucket: outline.bucket(id: bucketID),
                items: visibleItems(in: bucketID),
                itemID: $itemID.showingSelection(.detail, in: $compactColumn),
                filter: filterBinding,
                handlers: handlers
            )
        }
    }

    @ViewBuilder
    private var detailView: some View {
        if bucketID == .reviews {
            ReviewPaneView(row: selectedReviewRow)
        } else {
            detailToolbar(IssueDetailView(item: selectedItem, store: issues, replies: replies))
        }
    }

    /// Read, snooze and archive for the open row.
    private func actionToolbar(_ content: some View) -> some View {
        content.toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                InboxToolbarButtons(selection: selectedItem, handlers: handlers)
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
                _ = controller.didOpen(id: newID, autoMarkRead: autoMarkRead)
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
        itemID = id
    }

    /// Runs the GitHub poller, feeds it the Linear inbox for read state, and
    /// opens review rows. Restarts the poller when the GitHub account changes,
    /// so connecting loads pull requests at once.
    private func reviewTracking(_ content: some View) -> some View {
        content
            .task(id: github?.account?.login) {
                await reviewSync?.run()
            }
            .onAppear {
                reviewSync?.setRules(controller.rules)
                reviewSync?.updateNotifications(controller.items)
            }
            .onChange(of: controller.rules) { (_: [InboxRule], rules: [InboxRule]) in
                reviewSync?.setRules(rules)
            }
            .onChange(of: controller.items) { (_: [InboxItem], items: [InboxItem]) in
                reviewSync?.updateNotifications(items)
            }
            .onChange(of: reviewTab) { (_: ReviewTab, newTab: ReviewTab) in
                let rows: [ReviewRow] = reviewQueue.rows(for: newTab)
                if let reviewRowID, rows.contains(where: { $0.id == reviewRowID }) {
                    return
                }
                reviewRowID = nil
            }
            .onChange(of: reviewRowID) { (_: ReviewRow.ID?, newID: ReviewRow.ID?) in
                if let newID {
                    openReview(newID)
                }
            }
    }

    /// The Reviews bucket after the inbox rules ran.
    private var reviewQueue: ReviewQueue {
        if let reviewSync {
            return reviewSync.queue
        }
        let sample: ReviewQueue = SampleWorkspace.reviewQueue(seen: sampleReviewSeen)
        return InboxRuleEngine.filter(sample, rules: controller.rules).visible
    }

    private var selectedReviewRow: ReviewRow? {
        reviewRowID.flatMap { reviewQueue.row(id: $0) }
    }

    /// Selecting a row opens its review pane, marks the pull request seen, and
    /// marks its linked Linear review notifications read. Rows are never
    /// selected automatically, so only an explicit open counts.
    private func openReview(_ rowID: ReviewRow.ID) {
        if let reviewSync {
            for notificationID in reviewSync.markSeen(rowID: rowID) {
                _ = controller.setRead(true, id: notificationID)
            }
        } else if let row: ReviewRow = reviewQueue.row(id: rowID) {
            sampleReviewSeen.markSeen(row.pullRequest, at: Date())
        }
    }

    /// True while the split view is collapsed into a stack (iPhone).
    private var isCompact: Bool {
        #if os(iOS)
            horizontalSizeClass == .compact
        #else
            false
        #endif
    }

    /// Columns open the first row of an inbox; a stack opens none, so it
    /// stays on the list.
    private func firstItem(in bucket: InboxBucketID) -> InboxItem.ID? {
        isCompact ? nil : visibleItems(in: bucket).first?.id
    }

    /// A filter change can hide the open row. Stay near it instead of jumping to the top.
    private func keepSelectionVisible() {
        let items = controller.outline.bucket(id: bucketID)?.items ?? []
        itemID = InboxSelection.reconcile(
            itemID,
            visible: filters[bucketID].apply(to: items),
            previous: items
        )
    }

    /// The All/Unread choice of the bucket on screen. Each bucket keeps its own.
    private var filterBinding: Binding<InboxFilter> {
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
        controller.dismissFailure()
    }

    private var handlers: InboxActionHandlers {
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
            }
        )
    }

    private var focusedActions: InboxFocusedActions {
        // While the custom snooze sheet is open, menu shortcuts must not act on the row behind it.
        InboxFocusedActions(
            selection: customSnooze == nil ? selectedItem : nil,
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
    private func moveSelection(awayFrom removed: Set<InboxItem.ID>) {
        itemID = InboxSelection.next(after: itemID, in: visibleItems(in: bucketID), removing: removed)
    }

    private var selectedItem: InboxItem? {
        guard let itemID else {
            return nil
        }
        return controller.item(id: itemID)
    }

    /// With Unread on, the open row stays listed after it is marked read, so opening it
    /// does not make it jump away.
    private func visibleItems(in bucket: InboxBucketID) -> [InboxItem] {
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
    MainWindow(sync: .sample())
}
