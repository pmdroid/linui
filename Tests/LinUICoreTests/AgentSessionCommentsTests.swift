import Foundation
@testable import LinUICore
import Testing

struct AgentSessionCommentsTests {
    private let agent = Person(id: "agent", displayName: "Build Agent", avatarURL: nil)
    private let placeholder = "This thread is for an agent session with Build Agent."

    @Test func hidesLinkedAndPlaceholderThreads() {
        let comments = [
            comment("session-root"),
            comment("reply", parent: "session-root"),
            comment("nested", parent: "reply"),
            comment("api-root", sessionID: "another-session"),
            comment("api-reply", parent: "api-root"),
            comment("fallback", body: placeholder),
            comment("fallback-reply", parent: "fallback"),
            comment("orphaned-agent-reply", parent: "missing-root", sessionID: "older-session"),
            comment("ordinary"),
            comment("ordinary-reply", parent: "ordinary"),
        ]
        let threads = AgentSessionComments.issueThreads(
            comments,
            sessions: [session("session", root: "session-root")]
        )
        #expect(threads.map(\.id) == ["ordinary"])
        #expect(threads.first?.comments.map(\.id) == ["ordinary", "ordinary-reply"])
    }

    @Test func fallbackFormatsReplyBeforeSessionsLoad() {
        let item = InboxItem(
            id: "notification", type: "issueComment", category: .issue, createdAt: .distantPast,
            actor: agent, title: "Issue",
            message: NotificationMessage(
                comment: MessageBody(body: "Finished the build."),
                parentComment: MessageBody(body: placeholder)
            ),
            issueID: "issue", commentID: "reply", commentParentID: "root"
        )
        #expect(item.opensAgentSession)
        #expect(item.quotedParentComment == nil)
        #expect(item.snippet == "Finished the build.")
        #expect(item.summary == "Build Agent replied in agent session")
        #expect(LocalNotificationContent(item: item).subtitle == item.summary)
        #expect(item.matchingAgentSession(in: [
            session("newer", root: "other"),
            session("target", root: "root"),
        ])?.id
            == "target")

        var rootItem = item
        rootItem.message = NotificationMessage(comment: MessageBody(body: placeholder))
        #expect(rootItem.snippet.isEmpty)
        #expect(rootItem.visibleComment == nil)
    }

    private func comment(
        _ id: String,
        parent: String? = nil,
        body: String = "Comment",
        sessionID: String? = nil
    ) -> IssueComment {
        IssueComment(
            id: id, body: body, createdAt: .distantPast, url: nil, parentID: parent,
            author: agent, agentSessionID: sessionID
        )
    }

    private func session(_ id: String, root: String) -> LinearAgentSession {
        LinearAgentSession(
            id: id, status: .pending, agent: agent, threadCommentID: root,
            createdAt: .distantPast, updatedAt: .distantPast
        )
    }
}
