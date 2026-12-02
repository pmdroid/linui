import Foundation

public enum LinearAgentChat {
    public enum Side: Equatable, Sendable {
        case agent, user, system
    }

    public struct Row: Identifiable, Sendable {
        public let id: String
        public let side: Side
        public let isThinking: Bool
        public let startsGroup: Bool
        public fileprivate(set) var activities: [LinearAgentActivity]
    }

    public static func rows(
        detail: LinearAgentSessionDetail?,
        sent: [LinearAgentActivity] = [],
        viewerID: String? = nil
    ) -> [Row] {
        let activities = detail?.timeline ?? []
        var represented = Set(activities.compactMap(\.sourceCommentID))
        let comments = (detail?.threadMessages ?? []) + sent
        let unrepresented = comments.filter { represented.insert($0.id).inserted }
        let ordered = (activities + unrepresented).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        var rows: [Row] = []
        for original in ordered {
            guard let activity = cleaned(original) else { continue }
            let side = side(of: activity, viewerID: viewerID, creatorID: detail?.session.creator?.id)
            let thinking = isThinking(activity)
            if let last = rows.indices.last, thinking, rows[last].isThinking {
                rows[last].activities.append(activity)
            } else {
                rows.append(Row(
                    id: activity.id,
                    side: side,
                    isThinking: thinking,
                    startsGroup: rows.last?.side != side,
                    activities: [activity]
                ))
            }
        }
        return rows
    }

    private static func side(
        of activity: LinearAgentActivity,
        viewerID: String?,
        creatorID: String?
    ) -> Side {
        if activity.signal == .stop {
            return .system
        }
        switch activity.content {
        case .prompt:
            return .user
        case .unsupported:
            if let authorID = activity.author?.id, authorID == viewerID || authorID == creatorID {
                return .user
            }
            return .agent
        default:
            return .agent
        }
    }

    private static func isThinking(_ activity: LinearAgentActivity) -> Bool {
        guard activity.signal != .stop else { return false }
        switch activity.content {
        case .thought, .action: return true
        default: return false
        }
    }

    private static func cleaned(_ activity: LinearAgentActivity) -> LinearAgentActivity? {
        var activity = activity
        switch activity.content {
        case let .prompt(body):
            let text = withoutPlaceholder(body)
            guard !text.isEmpty || activity.signal == .stop else { return nil }
            activity.content = .prompt(text)
        case let .response(body):
            let text = withoutPlaceholder(body)
            if text == "Canceled in Linear" || text == "Asked to stop" {
                activity.signal = .stop
            }
            guard !text.isEmpty else { return nil }
            activity.content = .response(text)
        default:
            break
        }
        return activity
    }

    private static func withoutPlaceholder(_ text: String) -> String {
        text.components(separatedBy: .newlines).filter { line in
            let body = line
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ">")))
            return !body.lowercased().hasPrefix("this thread is for an agent session with ")
        }
        .joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
