import LinUICore
import SwiftUI

public struct MainWindow: View {
    @State private var sync: InboxSync
    /// Reply drafts live as long as the window, so they survive switching
    /// notifications.
    @State private var replies: ReplyComposer
    private let details: [String: IssueDetail]
    private let isAppActive: Bool

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PollSettings.activeIntervalKey)
    private var activeSeconds = PollConfiguration.default.activeInterval
    @AppStorage(PollSettings.inactiveIntervalKey)
    private var inactiveSeconds = PollConfiguration.default.inactiveInterval

    @State private var bucketID: InboxBucketID
    @State private var itemID: InboxItem.ID?
    @State private var showsUnreadOnly = false

    /// - Parameters:
    ///   - sync: kept for the life of the window; later values passed on
    ///     re-render are ignored, like any `@State` initial value.
    ///   - replies: kept for the life of the window like `sync`. Nil uses
    ///     the sample composer, which sends nothing.
    ///   - isAppActive: false while another app is frontmost.
    public init(
        sync: InboxSync,
        replies: ReplyComposer? = nil,
        details: [String: IssueDetail] = SampleWorkspace.details,
        isAppActive: Bool = true
    ) {
        _sync = State(initialValue: sync)
        _replies = State(initialValue: replies ?? .sample())
        self.details = details
        self.isAppActive = isAppActive
        let outline = InboxOrganizer.outline(for: sync.items)
        let initialBucket = outline.projects.first?.id ?? .all
        _bucketID = State(initialValue: initialBucket)
        _itemID = State(initialValue: outline.bucket(id: initialBucket)?.items.first?.id)
    }

    public var body: some View {
        let outline = InboxOrganizer.outline(for: sync.items)
        NavigationSplitView {
            SidebarView(
                outline: outline,
                projectColors: SampleWorkspace.projectColors,
                status: sync.status,
                onRefresh: { sync.refreshNow() },
                bucketID: $bucketID
            )
        } content: {
            InboxListView(
                bucket: outline.bucket(id: bucketID),
                items: visibleItems(in: bucketID, outline: outline),
                itemID: $itemID,
                showsUnreadOnly: $showsUnreadOnly
            )
        } detail: {
            let item = selectedItem(in: outline)
            IssueDetailView(
                item: item,
                detail: item?.issueID.flatMap { details[$0] },
                replies: replies
            )
        }
        #if os(macOS)
        .navigationSplitViewStyle(.balanced)
        #endif
        .preferredColorScheme(.dark)
        .background(LinUITheme.window)
        .frame(minWidth: 960, minHeight: 640)
        .focusedSceneValue(\.inboxSync, sync)
        .onAppear {
            sync.start(configuration: configuration, activity: activity)
        }
        .onDisappear {
            sync.stop()
        }
        .onChange(of: scenePhase) { _, _ in
            sync.setActivity(activity)
        }
        .onChange(of: isAppActive) { _, _ in
            sync.setActivity(activity)
        }
        .onChange(of: activeSeconds) { _, _ in
            sync.updateConfiguration(configuration)
        }
        .onChange(of: inactiveSeconds) { _, _ in
            sync.updateConfiguration(configuration)
        }
        .onChange(of: bucketID) { _, newBucket in
            itemID = visibleItems(in: newBucket, outline: outline).first?.id
        }
        .onChange(of: showsUnreadOnly) { _, _ in
            let visible = visibleItems(in: bucketID, outline: outline)
            guard let itemID, visible.contains(where: { $0.id == itemID }) else {
                itemID = visible.first?.id
                return
            }
        }
    }

    private var configuration: PollConfiguration {
        .fromSettings(activeSeconds: activeSeconds, inactiveSeconds: inactiveSeconds)
    }

    private var activity: AppActivity {
        scenePhase == .active && isAppActive ? .active : .inactive
    }

    private func selectedItem(in outline: InboxOutline) -> InboxItem? {
        guard let itemID else {
            return nil
        }
        return outline.all.items.first { $0.id == itemID }
    }

    private func visibleItems(in bucket: InboxBucketID, outline: InboxOutline) -> [InboxItem] {
        let items = outline.bucket(id: bucket)?.items ?? []
        guard showsUnreadOnly else {
            return items
        }
        return items.filter(\.isUnread)
    }
}

#Preview("Main window") {
    MainWindow(sync: .sample())
}
