import LinearAPI
import LinUICore
import SwiftUI

extension EnvironmentValues {
    @Entry var inboxDeepLink: Binding<URL?> = .constant(nil)
}

extension MainWindow {
    /// Opens the row a `linui://inbox/<id>` link points at: a notification
    /// banner or a click in the menu bar popover. `AppInbox` feeds polls to
    /// the controller and to local notifications.
    func deepLinks(_ content: some View) -> some View {
        content
            .onChange(of: controller.outline) { (_: InboxOutline, _: InboxOutline) in
                if let pending: InboxItem.ID = pendingReveal {
                    reveal(pending)
                }
            }
            .onChange(of: inboxDeepLink.wrappedValue, initial: true) { (_: URL?, url: URL?) in
                guard let url else { return }
                inboxDeepLink.wrappedValue = nil
                if case let .item(id)? = InboxDeepLink.target(from: url) {
                    reveal(id)
                } else {
                    openIssueLink(url)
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

    private func openIssueLink(_ url: URL) {
        guard let link = IssueDeepLink(url: url) else { return }
        let issue = LinkedIssue(id: link.issueID, identifier: link.issueID, title: "")
        pendingReveal = nil
        bucketID = .home
        homeSelection.open(.issue(issue), rowID: link.issueID)
        compactColumn = .detail
    }
}
