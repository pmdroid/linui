import LinearAPI
import LinUICore
import SwiftUI

public extension EnvironmentValues {
    @Entry var openAgentSession: (@MainActor (URL) async -> Bool)?
}

extension IssueDetailContent {
    static func notificationTab(_ item: InboxItem) -> IssueDetailTab {
        if item.opensAgentSession {
            return .agent
        }
        return item.commentID == nil ? .overview : .activity
    }

    var notifiedAgentSessionID: String? {
        guard let issueID = item.issueID else { return nil }
        let commentSessionID = detail?.comments.first { $0.id == item.commentID }?.agentSessionID
        return item.agentSessionID ?? commentSessionID
            ?? item.matchingAgentSession(in: agents?.linear?.sessions(forIssueID: issueID) ?? [])?.id
    }

    func issueThreads(_ detail: IssueDetail) -> [CommentThread] {
        AgentSessionComments.issueThreads(
            replies.comments(forIssue: detail.id, loaded: detail.comments),
            sessions: sessions(for: detail)
        )
    }

    func preferredReviewID(in detail: IssueDetail) -> String? {
        guard let agentPullRequest else { return nil }
        let key = PullRequestKey(url: agentPullRequest.url)
        return detail.attachments.first { attachment in
            attachment.id == agentPullRequest.id
                || (key != nil && attachment.pullRequest != nil && PullRequestKey(url: attachment.url) == key)
        }?.id ?? agentPullRequest.id
    }

    func reviewDetail(_ detail: IssueDetail) -> IssueDetail {
        guard let agentPullRequest,
              let preferredID = preferredReviewID(in: detail),
              !detail.attachments.contains(where: { $0.id == preferredID })
        else {
            return detail
        }
        var result = detail
        result.attachments.append(agentPullRequest)
        return result
    }

    func sessions(for detail: IssueDetail) -> [LinearAgentSession] {
        agents?.linear?.sessions(forIssueID: detail.id) ?? []
    }

    func hasAgent(_ detail: IssueDetail) -> Bool {
        item.opensAgentSession || detail.delegate != nil || detail
            .hasDelegationHistory == true || !sessions(for: detail).isEmpty
    }

    @ViewBuilder
    func tabLabel(_ candidate: IssueDetailTab, detail: IssueDetail) -> some View {
        if candidate == .agent {
            IssueAgentTabLabel(sessions: sessions(for: detail))
        } else {
            Text(title(of: candidate, in: detail))
        }
    }

    func agentInspector(for detail: IssueDetail) -> some View {
        IssueAgentInspector(
            delegate: detail.delegate,
            sessions: sessions(for: detail),
            canRemove: agents?.canRemoveDelegate == true,
            open: { viewAgentSession($0) },
            remove: {
                guard let agents else { return }
                try await agents.removeDelegate(issueID: detail.id)
                var updated = detail
                updated.delegate = nil
                updated.hasDelegationHistory = true
                store.store(updated)
                snapshot?.detail = updated
                if let refreshed = try? await store.refresh(id: detail.id) {
                    snapshot?.detail = refreshed
                }
                await agents.linear?.refresh(includeSelected: false)
            }
        )
    }

    func viewAgentSession(_ sessionID: String?) {
        guard let sessionID,
              let workspaceID = agents?.workspaceID,
              let url = AgentSessionDeepLink(sessionID: sessionID, workspaceID: workspaceID).url,
              let openAgentSession
        else {
            focusAgentTab(sessionID)
            return
        }
        Task {
            if await !openAgentSession(url) {
                focusAgentTab(sessionID)
            }
        }
    }

    private func focusAgentTab(_ sessionID: String?) {
        if let sessionID {
            agentSessionID = sessionID
        }
        tab = .agent
    }
}

struct AgentNotificationFocus: ViewModifier {
    let content: IssueDetailContent

    func body(content bodyContent: Content) -> some View {
        bodyContent
            .onChange(of: content.notifiedAgentSessionID, initial: true) { _, sessionID in
                guard let sessionID else { return }
                content.agentSessionID = sessionID
                content.tab = .agent
            }
            .task(id: content.agents?.linear == nil ? nil : content.notifiedAgentSessionID) {
                guard let sessionID = content.notifiedAgentSessionID else { return }
                await content.agents?.linear?.refreshDetail(id: sessionID)
            }
    }
}
