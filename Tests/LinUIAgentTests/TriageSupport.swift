import Foundation
@testable import LinUIAgent
import LinUICore

/// Records every inbox write. Triage tests assert that only a confirmed
/// action reaches it.
actor RecordingInboxActions: InboxActionPerforming {
    enum Call: Equatable {
        case setRead(Bool, String)
        case snooze(String, Date)
        case archive(String)
        case archiveAll(String)
        case unarchive([String])
    }

    private(set) var calls: [Call] = []

    func setRead(_ read: Bool, notificationID: String) async throws {
        calls.append(.setRead(read, notificationID))
    }

    func snooze(notificationID: String, until: Date) async throws {
        calls.append(.snooze(notificationID, until))
    }

    func archive(notificationID: String) async throws -> [String] {
        calls.append(.archive(notificationID))
        return [notificationID]
    }

    func archiveAll(issueID: String) async throws -> [String] {
        calls.append(.archiveAll(issueID))
        return []
    }

    func unarchive(notificationIDs: [String]) async throws {
        calls.append(.unarchive(notificationIDs))
    }
}

actor RecordingCommentCreator: CommentCreating {
    private(set) var sent: [NewComment] = []

    func createComment(_ comment: NewComment) async throws -> IssueComment {
        sent.append(comment)
        return IssueComment(
            id: comment.id,
            body: comment.body,
            createdAt: Date(),
            url: nil,
            parentID: comment.parentID,
            author: Person(id: "viewer", displayName: "You", avatarURL: nil)
        )
    }
}

actor RecordingAssigner: IssueAssigning {
    private(set) var assigned: [String: String] = [:]

    func assign(issueID: String, toUserID userID: String) async throws {
        assigned[issueID] = userID
    }
}

let triageEpoch = Date(timeIntervalSince1970: 1_800_000_000)

/// An unread issue comment row; `minutesAgo` orders rows, `updatedMinutes` sets the revision.
func triageItem(
    _ id: String,
    type: String = "issueCommentMention",
    minutesAgo: Int = 0,
    updatedMinutes: Int? = nil,
    read: Bool = false,
    teamKey: String? = "ENG"
) -> InboxItem {
    let created = triageEpoch.addingTimeInterval(TimeInterval(-minutesAgo * 60))
    return InboxItem(
        id: id,
        type: type,
        category: .issue,
        readAt: read ? created : nil,
        createdAt: created,
        updatedAt: updatedMinutes.map { triageEpoch.addingTimeInterval(TimeInterval($0 * 60)) } ?? created,
        actor: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil),
        title: "Title \(id)",
        message: NotificationMessage(comment: MessageBody(body: "Can you check \(id)?")),
        issueID: "issue-\(id)",
        issueIdentifier: "ENG-\(id)",
        commentID: "comment-\(id)",
        url: URL(string: "https://linear.app/acme/issue/ENG-\(id)"),
        teamID: teamKey.map { "team-\($0)" },
        teamKey: teamKey,
        teamName: teamKey
    )
}

/// A backend that suggests every write it may for every notification.
func greedyAnswer(_ prompt: AgentPrompt) -> String {
    let ids = prompt.context.compactMap { item in
        (try? JSONValue(data: Data(item.body.utf8)))?["id"]?.stringValue
    }
    let items = ids.map { id -> String in
        """
        {"id": "\(id)", "priority": "ignore", "summary": "Noise.", "actions": [
          {"type": "archive"}, {"type": "mark_read"}, {"type": "snooze", "snooze": "tomorrow"},
          {"type": "assign"}, {"type": "reply", "draft": "Will do."}]}
        """
    }
    return #"{"items": ["# + items.joined(separator: ",") + "]}"
}

@MainActor
struct TriageHarness {
    let actions = RecordingInboxActions()
    let creator = RecordingCommentCreator()
    let assigner = RecordingAssigner()
    let backend: FakeBackend
    let inbox: InboxController
    let triage: TriageCoordinator
    let replies: ReplyComposer

    init(
        items: [InboxItem],
        rules: [InboxRule] = [],
        planner: TriagePlanner = TriagePlanner(batchSpacing: .zero),
        answer: @escaping @Sendable (AgentPrompt) throws -> String = greedyAnswer
    ) {
        backend = FakeBackend(answer: answer)
        inbox = InboxController(items: items, actions: actions, rules: rules, now: { triageEpoch })
        triage = TriageCoordinator(
            inbox: inbox,
            backend: backend,
            agentName: "Fake",
            assigner: assigner,
            planner: planner,
            now: { triageEpoch },
            sleep: { _ in }
        )
        replies = ReplyComposer(creator: creator)
    }

    /// Claims the viewer, which starts the first run, and waits for it.
    func start(viewer: String = "viewer") async {
        triage.claim(viewerID: viewer)
        await triage.waitUntilIdle()
    }
}

func agentFixture(_ name: String, file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

func linearFixture(_ name: String, file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("LinearAPITests/Fixtures/\(name)")
    return try Data(contentsOf: url)
}
