import GitHubAPI
import LinUICore
import SwiftUI

/// The Reviews bucket's part of the main window: the GitHub poller, the
/// queue after the inbox rules ran, and opening a row.
extension MainWindow {
    /// Runs the GitHub poller, feeds it the Linear inbox for read state, and
    /// opens review rows. Restarts the poller when the GitHub account changes,
    /// so connecting loads pull requests at once.
    func reviewTracking(_ content: some View) -> some View {
        content
            .task(id: github?.account?.login) {
                if appInbox?.reviewSync !== reviewSync {
                    await reviewSync?.run()
                }
            }
            .onAppear {
                reviewSync?.setRules(controller.rules, exceptions: controller.exceptions)
                reviewSync?.updateNotifications(controller.items)
            }
            .onChange(of: controller.rules) { (_: [InboxRule], rules: [InboxRule]) in
                reviewSync?.setRules(rules, exceptions: controller.exceptions)
            }
            .onChange(of: controller.exceptions) { (_: Set<String>, exceptions: Set<String>) in
                reviewSync?.setRules(controller.rules, exceptions: exceptions)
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
    }

    /// The Reviews bucket after the inbox rules ran.
    var reviewQueue: ReviewQueue {
        filteredReviews.visible
    }

    var selectedReviewRow: ReviewRow? {
        reviewRowID.flatMap { reviewQueue.row(id: $0) }
    }

    /// Selecting a row opens its review pane, marks the pull request seen, and
    /// marks its linked Linear review notifications read. Rows are never
    /// selected automatically, so only an explicit open counts.
    func openReview(_ rowID: ReviewRow.ID) {
        if let row = reviewQueue.row(id: rowID) ?? filteredReviews.muted.first(where: { $0.id == rowID }) {
            markReviewsRead([row])
        }
    }

    func markReviewsRead(_ rows: [ReviewRow]) {
        if let reviewSync {
            let ids = Set(rows.flatMap { reviewSync.markSeen(rowID: $0.id) })
            _ = controller.markRead(ids: ids.sorted())
        } else {
            for row in rows {
                sampleReviewSeen.markSeen(row.pullRequest, at: Date())
            }
        }
    }
}
