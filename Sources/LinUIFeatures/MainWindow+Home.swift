import LinearAPI
import LinUICore
import SwiftUI

struct HomeSelection {
    var rowID: String?
    var destination: HomeDestination?
    var revision = 0

    mutating func open(_ destination: HomeDestination, rowID: String) {
        self.rowID = rowID
        self.destination = destination
        revision += 1
    }
}

extension MainWindow {
    var homeBoard: some View {
        HomeBoardView(
            workspaceID: workspaceID,
            workspace: appInbox?.workspace,
            githubTokens: appInbox?.githubTokens,
            githubLogin: github?.account?.login,
            reviewQueue: { reviewQueue },
            hiddenProjects: projectControls?.state.hiddenIDs ?? [],
            selectedID: homeSelection.rowID,
            open: { row, destination in
                homeSelection.open(destination, rowID: row.id)
                compactColumn = .detail
            }
        )
    }

    @ViewBuilder
    var homeDetail: some View {
        switch homeSelection.destination {
        case let .issue(issue):
            homeIssue(issue)
        case let .agent(issue, sessionID):
            homeIssue(issue, sessionID: sessionID)
        case let .review(issue?, row):
            homeIssue(issue, review: row)
        case let .review(nil, row):
            ReviewPaneView(row: row).id(homeSelection.revision)
        case nil:
            ContentUnavailableView(
                "No work selected",
                systemImage: "house",
                description: Text("Choose a row in Home.")
            )
        }
    }

    private func homeIssue(
        _ issue: LinkedIssue,
        sessionID: String? = nil,
        review: ReviewRow? = nil
    ) -> some View {
        let item = InboxItem(
            id: "home:\(issue.id)", type: "IssueNotification", category: .issue,
            createdAt: .distantPast, actor: Person(id: "", displayName: "", avatarURL: nil),
            title: issue.title, issueID: issue.id, issueIdentifier: issue.identifier,
            url: issue.url, agentSessionID: sessionID
        )
        let attachment = review.map { row in
            IssueAttachment(
                id: row.pullRequest.key.id,
                title: row.pullRequest.title,
                subtitle: nil,
                url: row.pullRequest.key.url,
                sourceType: "github"
            )
        }
        return IssueDetailView(item: item, store: issues, replies: replies, initialPullRequest: attachment)
            .id(homeSelection.revision)
    }
}
