import LinUICore
import SwiftUI

extension IssueDetailContent {
    func reviewDetail(_ detail: IssueDetail) -> IssueDetail {
        guard let agentPullRequest,
              !detail.attachments.contains(where: { $0.id == agentPullRequest.id })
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
        detail.delegate != nil || detail.hasDelegationHistory == true || !sessions(for: detail).isEmpty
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
            open: {
                agentSessionID = $0
                tab = .agent
            },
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
}
