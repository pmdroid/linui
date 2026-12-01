import Foundation
@testable import LinUICore

func item(
    id: String,
    type: String = "issueComment",
    category: InboxCategory = .issue,
    createdAt: Date? = nil,
    projectID: String? = nil,
    projectName: String? = nil,
    projectColor: String? = nil,
    projectIcon: String? = nil,
    pullRequestID: String? = nil,
    minutesAgo: Int = 0,
    read: Bool = false
) -> InboxItem {
    let created = createdAt ?? Date(timeIntervalSince1970: 1_700_000_000 - TimeInterval(minutesAgo * 60))
    return InboxItem(
        id: id,
        type: type,
        category: category,
        readAt: read ? created : nil,
        createdAt: created,
        actor: Person(id: "actor", displayName: "Maya Chen", avatarURL: nil),
        title: "Title \(id)",
        message: NotificationMessage(comment: MessageBody(body: "Snippet")),
        projectID: projectID,
        projectName: projectName,
        projectColor: projectColor,
        projectIcon: projectIcon,
        pullRequestID: pullRequestID
    )
}
