import Foundation

public enum AgentSessionComments {
    static func placeholderAgent(in body: String?) -> String? {
        let prefix = "This thread is for an agent session with "
        guard let text = body?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.hasPrefix(prefix), text.hasSuffix("."), !text.contains(where: \.isNewline)
        else { return nil }
        let name = text.dropFirst(prefix.count).dropLast().trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    public static func issueThreads(
        _ comments: [IssueComment],
        sessions: [LinearAgentSession]
    ) -> [CommentThread] {
        let sessionRoots = Set(sessions.compactMap(\.threadCommentID))
        return CommentThreading.threads(comments).filter { thread in
            !sessionRoots.contains(thread.id) && !thread.comments.contains { comment in
                comment
                    .agentSessionID != nil ||
                    (comment.id == thread.id && placeholderAgent(in: comment.body) != nil)
            }
        }
    }
}

public extension InboxItem {
    var placeholderAgentName: String? {
        AgentSessionComments.placeholderAgent(in: message.parentComment?.body)
            ?? AgentSessionComments.placeholderAgent(in: message.comment?.body)
    }

    var eventActorName: String {
        agentName ?? placeholderAgentName ?? actor.displayName
    }

    var opensAgentSession: Bool {
        agentSessionID != nil || placeholderAgentName != nil
    }

    var visibleComment: MessageBody? {
        AgentSessionComments.placeholderAgent(in: message.comment?.body) == nil ? message.comment : nil
    }

    var quotedParentComment: MessageBody? {
        opensAgentSession ? nil : message.parentComment
    }

    func matchingAgentSession(in sessions: [LinearAgentSession]) -> LinearAgentSession? {
        if let agentSessionID {
            return sessions.first { $0.id == agentSessionID }
        }
        guard let rootID = commentParentID ?? commentID else { return nil }
        return sessions.first { $0.threadCommentID == rootID }
    }
}
