import Foundation
import LinUICore
import Testing

struct LinearAgentChatTests {
    @Test func assignsSidesAndGroupsConsecutiveSteps() {
        let rows = LinearAgentChat.rows(detail: detail([
            message(1, .prompt("Start")),
            message(2, .thought("Read the issue")),
            message(3, .action(action: "Read", parameter: "Issue", result: "Done")),
            message(4, .response("Ready")),
            message(5, .elicitation("Which option?")),
            message(6, .error("Failed")),
            message(7, .thought("Try again")),
            message(8, .prompt("Stop"), signal: .stop),
            message(9, .response("Canceled in Linear")),
        ]))
        #expect(rows.map(\.side) == [.user, .agent, .agent, .agent, .agent, .agent, .system, .system])
        #expect(rows.map(\.startsGroup) == [true, true, false, false, false, false, true, false])
        #expect(rows.filter { $0.isThinking }.map { $0.activities.map(\.id) } == [["2", "3"], ["7"]])
    }

    @Test func hidesPlaceholderRowsAndQuotedParents() {
        let placeholder = "This thread is for an agent session with Paws."
        let rows = LinearAgentChat.rows(detail: detail([
            message(1, .prompt(placeholder)),
            message(2, .prompt("> \(placeholder)\n\nPlease continue.")),
        ]))
        #expect(rows.flatMap(\.activities).map(\.content) == [.prompt("Please continue.")])
    }

    @Test func mergesThreadCommentsAndSentRepliesWithTheirPromptActivities() {
        let comment = message(1, .prompt("Start"))
        var prompt = message(2, .prompt("Start"))
        prompt.sourceCommentID = comment.id
        let sent = message(3, .prompt("Please continue."))
        let rows = LinearAgentChat.rows(
            detail: detail([prompt], threadMessages: [comment, sent]),
            sent: [sent]
        )
        #expect(rows.map(\.id) == [prompt.id, sent.id])
        #expect(rows.map(\.side) == [.user, .user])
        #expect(rows.map(\.startsGroup) == [true, false])
    }

    @Test func sessionViewsUseTheSharedTranscript() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LinUIFeatures")
        let transcriptUsers = ["IssueAgentTab.swift", "LinearAgentSessionChat.swift"]
        for file in transcriptUsers {
            let code = try String(contentsOf: source.appendingPathComponent(file), encoding: .utf8)
            #expect(code.contains("LinearAgentChatTranscript("))
        }
        let chatUsers = ["LinearAgentsTab.swift", "AgentSessionOverviewDetail.swift"]
        for file in chatUsers {
            let code = try String(contentsOf: source.appendingPathComponent(file), encoding: .utf8)
            #expect(code.contains("LinearAgentSessionChat("))
        }
    }

    private func detail(
        _ activities: [LinearAgentActivity],
        threadMessages: [LinearAgentActivity] = []
    ) -> LinearAgentSessionDetail {
        let session = LinearAgentSession(
            id: "session",
            status: .active,
            agent: Person(id: "paws", displayName: "Paws", avatarURL: nil),
            createdAt: .distantPast,
            updatedAt: .distantPast
        )
        return LinearAgentSessionDetail(
            session: session,
            activities: activities,
            threadMessages: threadMessages
        )
    }

    private func message(
        _ index: Int,
        _ content: LinearAgentActivity.Content,
        signal: LinearAgentActivity.Signal? = nil
    ) -> LinearAgentActivity {
        LinearAgentActivity(
            id: String(index),
            createdAt: Date(timeIntervalSince1970: Double(index)),
            content: content,
            signal: signal
        )
    }
}
