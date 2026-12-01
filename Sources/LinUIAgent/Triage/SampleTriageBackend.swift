import Foundation

/// A stand-in agent for the sample workspace, so triage can be shown
/// offline. It reads the same prompt a real backend gets and answers with
/// rule-of-thumb suggestions in the triage schema. Nothing leaves the Mac.
public struct SampleTriageBackend: AgentBackend {
    public let kind = AgentBackendKind.codexACP
    /// A short pause per prompt, so the "triaging" state shows.
    public var delay: Duration

    public init(delay: Duration = .milliseconds(700)) {
        self.delay = delay
    }

    public func startSession() async throws -> any AgentSession {
        SampleTriageSession(id: "sample", delay: delay)
    }

    public func shutdown() async {}

    /// The answer for one prompt, as the agent's JSON text.
    public static func answer(_ prompt: AgentPrompt) -> String {
        let items: [JSONValue] = prompt.context.compactMap { item in
            guard let context = try? JSONValue(data: Data(item.body.utf8)) else {
                return nil
            }
            return suggestion(for: context)
        }
        let data = (try? JSONValue.object(["items": .array(items)]).encoded()) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? "{}"
    }

    static func suggestion(for context: JSONValue) -> JSONValue? {
        guard let id = context["id"]?.stringValue else {
            return nil
        }
        let type = context["type"]?.stringValue ?? ""
        let actor = context["actor"]?.stringValue ?? "Someone"
        let firstName = actor.split(separator: " ").first.map(String.init) ?? actor
        let subject = context["issue"]?.stringValue ?? context["title"]?.stringValue ?? "this"
        let allowed = Set((context["availableActions"]?.arrayValue ?? []).compactMap(\.stringValue))
        let verdict = verdict(type: type, firstName: firstName, subject: subject, context: context)
        let actions = verdict.actions.filter { action in
            action["type"]?.stringValue.map(allowed.contains) ?? false
        }
        var fields: [String: JSONValue] = [
            "id": .string(id),
            "priority": .string(verdict.priority),
            "summary": .string(verdict.summary),
            "actions": .array(actions),
        ]
        fields["reason"] = verdict.reason.map(JSONValue.string)
        return .object(fields)
    }

    private struct Verdict {
        var priority: String
        var summary: String
        var reason: String?
        var actions: [JSONValue]
    }

    private static func verdict(
        type: String,
        firstName: String,
        subject: String,
        context: JSONValue
    ) -> Verdict {
        let urgentIssue = context["issueDetail"]?["priority"]?.stringValue == "Urgent"
        switch type {
        case "issueCommentMention", "issueNewComment", "projectUpdateMentionPrompt":
            return Verdict(
                priority: urgentIssue || type == "issueCommentMention" ? "urgent" : "soon",
                summary: "\(firstName) is asking you directly about \(subject).",
                reason: "A direct question waits on you. A short reply keeps \(subject) moving.",
                actions: [
                    ["type": "reply", "draft": .string("Thanks \(firstName), I’ll take a look today.")],
                    ["type": "open_pr"],
                    ["type": "open_issue"],
                ]
            )
        case "issueReviewRequested", "pullRequestReviewRequested":
            return Verdict(
                priority: "soon",
                summary: "You’re a requested reviewer on \(subject).",
                reason: nil,
                actions: [
                    ["type": "open_pr"],
                    ["type": "open_issue"],
                    ["type": "snooze", "snooze": "oneHour"],
                ]
            )
        case "issuePriorityUrgent":
            return Verdict(
                priority: "urgent",
                summary: "\(subject) was raised to Urgent.",
                reason: "Urgent issues usually need an owner today.",
                actions: [["type": "assign"], ["type": "open_issue"]]
            )
        case "issueAssignedToYou", "issueDue":
            return Verdict(
                priority: "later",
                summary: type == "issueDue" ? "\(subject) is due soon." : "\(subject) is now yours.",
                reason: nil,
                actions: [
                    ["type": "snooze", "snooze": "tomorrow"],
                    ["type": "open_issue"],
                    ["type": "archive"],
                ]
            )
        default:
            return Verdict(
                priority: "ignore",
                summary: "An update on \(subject) that needs nothing from you.",
                reason: nil,
                actions: [["type": "archive"], ["type": "mark_read"]]
            )
        }
    }
}

private struct SampleTriageSession: AgentSession {
    let id: String
    let delay: Duration

    func prompt(_ prompt: AgentPrompt) async throws -> AgentReply {
        do {
            try await Task.sleep(for: delay)
        } catch {
            throw AgentError.cancelled
        }
        return try AgentReply.answering(prompt, text: SampleTriageBackend.answer(prompt))
    }

    func cancel() async {}
}
