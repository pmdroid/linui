import LinUICore
import SwiftUI

public struct MainWindow: View {
    private let outline: InboxOutline
    private let details: [String: IssueDetail]

    @State private var bucketID: InboxBucketID
    @State private var itemID: InboxItem.ID?
    @State private var showsUnreadOnly = false

    public init(
        items: [InboxItem] = SampleWorkspace.items,
        details: [String: IssueDetail] = SampleWorkspace.details
    ) {
        let outline = InboxOrganizer.outline(for: items)
        self.outline = outline
        self.details = details
        let initialBucket = outline.projects.first?.id ?? .all
        _bucketID = State(initialValue: initialBucket)
        _itemID = State(initialValue: outline.bucket(id: initialBucket)?.items.first?.id)
    }

    public var body: some View {
        NavigationSplitView {
            SidebarView(
                outline: outline,
                projectColors: SampleWorkspace.projectColors,
                bucketID: $bucketID
            )
        } content: {
            InboxListView(
                bucket: outline.bucket(id: bucketID),
                items: visibleItems,
                itemID: $itemID,
                showsUnreadOnly: $showsUnreadOnly
            )
        } detail: {
            IssueDetailView(item: selectedItem, detail: selectedDetail)
        }
        #if os(macOS)
        .navigationSplitViewStyle(.balanced)
        #endif
        .preferredColorScheme(.dark)
        .background(LinUITheme.window)
        .frame(minWidth: 960, minHeight: 640)
        .onChange(of: bucketID) { _, newBucket in
            itemID = visibleItems(in: newBucket).first?.id
        }
        .onChange(of: showsUnreadOnly) { _, _ in
            guard let itemID, visibleItems.contains(where: { $0.id == itemID }) else {
                itemID = visibleItems.first?.id
                return
            }
        }
    }

    private var visibleItems: [InboxItem] {
        visibleItems(in: bucketID)
    }

    private var selectedItem: InboxItem? {
        guard let itemID else {
            return nil
        }
        return outline.all.items.first { $0.id == itemID }
    }

    private var selectedDetail: IssueDetail? {
        guard let issueID = selectedItem?.issueID else {
            return nil
        }
        return details[issueID]
    }

    private func visibleItems(in bucket: InboxBucketID) -> [InboxItem] {
        let items = outline.bucket(id: bucket)?.items ?? []
        guard showsUnreadOnly else {
            return items
        }
        return items.filter(\.isUnread)
    }
}

#Preview("Main window") {
    MainWindow()
}
