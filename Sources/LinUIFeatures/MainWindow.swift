import GitHubAPI
import LinUICore
import SwiftUI

public struct MainWindow: View {
    @State private var sync: InboxSync
    /// Rows as shown: the latest poll with read, snooze, and archive changes on top.
    @State private var controller: InboxController
    /// Reply drafts live as long as the window, so they survive switching
    /// notifications.
    @State private var replies: ReplyComposer
    /// Issue details, loaded when a notification is selected and cached for
    /// the life of the window.
    @State private var issues: IssueDetailStore
    /// Polls GitHub for the Reviews bucket. Nil shows the sample pull requests.
    @State private var reviewSync: ReviewQueueSync?
    private let isAppActive: Bool

    @Environment(\.scenePhase) private var scenePhase
    /// Local notifications. Absent in previews.
    @Environment(InboxNotifier.self) private var notifier: InboxNotifier?
    /// GitHub sign-in. Absent in previews.
    @Environment(GitHubConnection.self) private var github: GitHubConnection?
    @AppStorage(PollSettings.activeIntervalKey)
    private var activeSeconds = PollConfiguration.default.activeInterval
    @AppStorage(PollSettings.inactiveIntervalKey)
    private var inactiveSeconds = PollConfiguration.default.inactiveInterval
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

    /// - Parameters:
    ///   - sync: kept for the life of the window; later values passed on
    ///     re-render are ignored, like any `@State` initial value. Its
    ///     `actions` send read, snooze, and archive changes.
    ///   - replies: kept for the life of the window like `sync`. Nil uses
    ///     the sample composer, which sends nothing.
    ///   - issues: kept for the life of the window like `sync`. Nil serves
    ///     the sample workspace's issues.
    ///   - reviews: kept for the life of the window like `sync`. Nil shows
    ///     sample pull requests in the Reviews bucket.
    ///   - isAppActive: false while another app is frontmost.
    public init(
        sync: InboxSync,
        replies: ReplyComposer? = nil,
        issues: IssueDetailStore? = nil,
        reviews: ReviewQueueSync? = nil,
        isAppActive: Bool = true
    ) {
        let controller = InboxController(
            items: sync.items,
            actions: sync.actions,
            onConfirmed: { [weak sync] in sync?.refreshNow() }
        )
        _sync = State(initialValue: sync)
        _controller = State(initialValue: controller)
        _replies = State(initialValue: replies ?? .sample())
        _issues = State(initialValue: issues ?? IssueDetailStore(fetcher: SampleIssueFetcher()))
        _reviewSync = State(initialValue: reviews)
        self.isAppActive = isAppActive
        let outline = controller.outline
        let initialBucket = outline.projects.first?.id ?? .all
        _bucketID = State(initialValue: initialBucket)
        _itemID = State(initialValue: outline.bucket(id: initialBucket)?.items.first?.id)
    }

    /// The body is split into small, separately typed pieces: as one modifier chain
    /// it was too large for the type checker to finish in time.
    public var body: some View {
        reviewTracking(notifications(polling(selectionTracking(actionChrome(splitView)))))
            .preferredColorScheme(.dark)
            .background(LinUITheme.window)
            .frame(minWidth: 960, minHeight: 640)
    }

    private var splitView: some View {
        let outline: InboxOutline = controller.outline
        return NavigationSplitView {
            SidebarView(
                outline: outline,
                status: sync.status,
                reviewsUnreadCount: reviewQueue.unreadCount,
                onRefresh: { sync.refreshNow() },
                bucketID: $bucketID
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
                rowID: $reviewRowID
            )
        } else {
            InboxListView(
                bucket: outline.bucket(id: bucketID),
                items: visibleItems(in: bucketID),
                itemID: $itemID,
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
            IssueDetailView(item: selectedItem, store: issues, replies: replies)
        }
    }

    /// Toolbar, undo and error banners, the custom snooze sheet, and menu commands.
    private func actionChrome(_ content: some View) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    InboxToolbarButtons(selection: selectedItem, handlers: handlers)
                }
            }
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
                itemID = visibleItems(in: newBucket).first?.id
            }
            .onChange(of: filters) { (_: InboxFilters, _: InboxFilters) in
                keepSelectionVisible()
            }
            .onChange(of: itemID) { (_: InboxItem.ID?, newID: InboxItem.ID?) in
                _ = controller.didOpen(id: newID, autoMarkRead: autoMarkRead)
            }
    }

    /// Starts and tunes the poller and feeds each poll into the controller.
    private func polling(_ content: some View) -> some View {
        content
            .focusedSceneValue(\.inboxSync, sync)
            .onAppear {
                sync.start(configuration: configuration, activity: activity)
            }
            .onDisappear {
                sync.stop()
            }
            .onChange(of: sync.items) { (_: [InboxItem], items: [InboxItem]) in
                controller.applyPoll(items)
            }
            .onChange(of: scenePhase) { (_: ScenePhase, _: ScenePhase) in
                sync.setActivity(activity)
            }
            .onChange(of: isAppActive) { (_: Bool, _: Bool) in
                sync.setActivity(activity)
            }
            .onChange(of: activeSeconds) { (_: TimeInterval, _: TimeInterval) in
                sync.updateConfiguration(configuration)
            }
            .onChange(of: inactiveSeconds) { (_: TimeInterval, _: TimeInterval) in
                sync.updateConfiguration(configuration)
            }
    }

    /// Feeds each poll to local notifications and opens the row a banner points at.
    private func notifications(_ content: some View) -> some View {
        content
            .onAppear {
                notifier?.connect(controller: controller, actions: sync.actions)
            }
            .onChange(of: sync.status.lastSyncedAt) { (_: Date?, _: Date?) in
                notifier?.didPoll(items: sync.items, diff: sync.lastDiff)
            }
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
                reviewSync?.updateNotifications(controller.items)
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

    private var reviewQueue: ReviewQueue {
        reviewSync?.queue ?? SampleWorkspace.reviewQueue(seen: sampleReviewSeen)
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

    private var configuration: PollConfiguration {
        .fromSettings(activeSeconds: activeSeconds, inactiveSeconds: inactiveSeconds)
    }

    private var activity: AppActivity {
        scenePhase == .active && isAppActive ? .active : .inactive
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
