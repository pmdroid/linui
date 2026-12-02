import Foundation

public enum IssueAgentSessions {
    public static func selected(
        from sessions: [LinearAgentSession],
        preferredID: String? = nil
    ) -> LinearAgentSession? {
        sessions.first { $0.id == preferredID }
            ?? sessions.first(where: \.isRunning)
            ?? sessions.first
    }

    public static func pollDelay(
        session: LinearAgentSession?,
        unchangedFor seconds: TimeInterval
    ) -> TimeInterval? {
        guard let session else { return 20 }
        if session.dismissedAt != nil || session.status.isFinished || session.status == .awaitingInput {
            return seconds >= 120 ? nil : 20
        }
        return 5
    }

    public static func answers(in question: String) -> [String] {
        let lines = question.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        let bullets = lines.compactMap { line -> String? in
            guard let marker = line.range(of: #"^(?:[-*+] |\d+[.)] )"#, options: .regularExpression)
            else { return nil }
            return cleanAnswer(String(line[marker.upperBound...]))
        }
        if bullets.count >= 2 {
            return unique(bullets)
        }
        guard let line = lines.last, line.hasSuffix("?") else { return [] }
        let choices = String(line.dropLast()).replacingOccurrences(
            of: #"^(?:Would you (?:prefer|like)|Do you want|Should (?:I|we)|Choose|Pick)\s+"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        let answers = choices.components(separatedBy: " or ").compactMap(cleanAnswer)
        guard answers.count == 2, answers.allSatisfy({ $0.count <= 90 }) else { return [] }
        return unique(answers)
    }

    private static func cleanAnswer(_ text: String) -> String? {
        let answer = text
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "*`:,")))
        return answer.isEmpty ? nil : answer
    }

    private static func unique(_ answers: [String]) -> [String] {
        var seen = Set<String>()
        let result = answers.filter { seen.insert($0).inserted }
        return result.count >= 2 ? result : []
    }
}

public extension LinearAgentSessionDetail {
    var openQuestion: LinearAgentActivity? {
        guard session.status == .awaitingInput, session.dismissedAt == nil else { return nil }
        return timeline.last {
            switch $0.content {
            case .elicitation, .prompt: true
            default: false
            }
        }.flatMap { activity in
            if case .elicitation = activity.content {
                return activity
            }
            return nil
        }
    }

    var latestError: LinearAgentActivity? {
        guard session.status == .error else { return nil }
        return timeline.last {
            if case .error = $0.content {
                return true
            }
            return false
        }
    }
}

public extension LinearAgentSession {
    var issueStatus: LinearAgentSessionStatus {
        dismissedAt == nil ? status : .complete
    }
}
