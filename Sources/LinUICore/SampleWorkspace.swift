import Foundation

/// The sample workspace's server: serves its rows to `PollScheduler` and keeps read,
/// snooze, and archive changes in memory, so a poll shows them like Linear would.
/// A snoozed row comes back once its snooze time has passed.
public actor SampleInbox: InboxFetching, InboxActionPerforming {
    private var rows: [InboxItem]
    private var snoozed: [InboxItem.ID: Date] = [:]
    private var archived: [InboxItem.ID: InboxItem] = [:]
    private let now: @Sendable () -> Date

    public init(
        items: [InboxItem] = SampleWorkspace.items,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        rows = items
        self.now = now
    }

    public func fetchInbox() async throws -> InboxFetchResult {
        let current = now()
        snoozed = snoozed.filter { $0.value > current }
        return InboxFetchResult(items: rows.filter { snoozed[$0.id] == nil })
    }

    public func setRead(_ read: Bool, notificationID: String) async throws {
        setRead(read, ids: [notificationID])
    }

    /// Marks every listed row read in one step, like the batched Linear request.
    public func markRead(notificationIDs: [String]) async throws {
        setRead(true, ids: Set(notificationIDs))
    }

    /// Marks every listed row unread in one step.
    public func markUnread(notificationIDs: [String]) async throws {
        setRead(false, ids: Set(notificationIDs))
    }

    private func setRead(_ read: Bool, ids: Set<String>) {
        let readAt = read ? now() : nil
        rows = rows.map { row in
            guard ids.contains(row.id) else {
                return row
            }
            var changed = row
            changed.readAt = readAt
            return changed
        }
    }

    public func snooze(notificationID: String, until: Date) async throws {
        snoozed[notificationID] = until
    }

    public func archive(notificationID: String) async throws -> [String] {
        take { $0.id == notificationID }
    }

    /// Archives every listed row in one step. The undo brings them all back.
    public func archive(notificationIDs: [String]) async throws -> [String] {
        let ids = Set(notificationIDs)
        return take { ids.contains($0.id) }
    }

    public func archiveAll(issueID: String) async throws -> [String] {
        take { $0.issueID == issueID }
    }

    public func unarchive(notificationIDs: [String]) async throws {
        for id in notificationIDs {
            if let row = archived.removeValue(forKey: id) {
                rows.append(row)
            }
        }
    }

    private func take(where matches: (InboxItem) -> Bool) -> [String] {
        let taken = rows.filter(matches)
        rows.removeAll(where: matches)
        for row in taken {
            archived[row.id] = row
        }
        return taken.map(\.id)
    }
}

/// Fictional Northwind inbox used by the placeholder window.
/// Names, projects, and issues are sample data, not a live workspace.
public enum SampleWorkspace {
    public static let name = "Northwind"
    public static let viewerName = "Pascal M."
    public static let viewer = Person(id: "pascal", displayName: viewerName, avatarURL: nil)

    public static let projectColors: [String: String] = [
        "atlas-sync": "#5E6AD2",
        "billing-v2": "#F2C94C",
        "mobile-onboarding": "#4CB782",
        "search-revamp": "#F2994A",
    ]

    /// Linear sends an emoji or one of its icon names. Mobile Onboarding uses
    /// an emoji and Search Revamp a named icon, so both sidebar markers show.
    public static let projectIcons: [String: String] = [
        "mobile-onboarding": "📱",
        "search-revamp": "Search",
    ]

    public static let items: [InboxItem] =
        atlasSync
            + issueItems(
                idPrefix: "billing",
                identifierPrefix: "BIL",
                projectID: "billing-v2",
                projectName: "Billing v2",
                titles: [
                    "Invoice PDF drops the tax line",
                    "Webhook retries stamp the wrong customer",
                    "Proration ignores a paused subscription",
                ],
                startingMinutesAgo: 200
            )
            + issueItems(
                idPrefix: "mobile",
                identifierPrefix: "MOB",
                projectID: "mobile-onboarding",
                projectName: "Mobile Onboarding",
                titles: [
                    "Welcome screen skips the workspace name",
                    "Push permission prompt fires twice",
                    "Offline tour never marks complete",
                    "Avatar crop loses the face",
                    "Magic link opens the wrong team",
                ],
                startingMinutesAgo: 320
            )
            + issueItems(
                idPrefix: "search",
                identifierPrefix: "SRH",
                projectID: "search-revamp",
                projectName: "Search Revamp",
                titles: [
                    "Recent issues ignore the project filter",
                    "Cmd-K ranking favors archived docs",
                ],
                startingMinutesAgo: 480
            )
            + issueItems(
                idPrefix: "none",
                identifierPrefix: "ARC",
                projectID: nil,
                projectName: nil,
                titles: [
                    "Keyboard shortcut cheatsheet is stale",
                    "Notification sound plays twice",
                    "Empty states use the wrong icon",
                    "Time zone jumps on travel",
                ],
                startingMinutesAgo: 600
            )
            + reviews
            + other

    public static let details: [String: IssueDetail] = [
        "issue-arc-482": arc482,
    ]

    private static let actors = [
        "Priya Raman",
        "Jonas Weber",
        "Leo Duarte",
        "Sam Okafor",
        "Maya Chen",
    ]

    private static func issueItems(
        idPrefix: String,
        identifierPrefix: String,
        projectID: String?,
        projectName: String?,
        titles: [String],
        startingMinutesAgo: Int
    ) -> [InboxItem] {
        let types = [
            "issueNewComment",
            "issueAssignedToYou",
            "issueCommentMention",
            "issuePriorityUrgent",
            "issueDue",
        ]
        return titles.enumerated().map { index, title in
            let actor = actors[index % actors.count]
            let type = types[index % types.count]
            let hasBody = type == "issueNewComment" || type == "issueCommentMention"
            return note(
                id: "\(idPrefix)-\(index)",
                actorID: actor.lowercased().replacingOccurrences(of: " ", with: "-"),
                actor: actor,
                type: type,
                minutes: startingMinutesAgo + (index * 20),
                title: title,
                body: hasBody ? "Update on \(title.lowercased()). @Pascal, can you take a look?" : nil,
                issueID: "\(idPrefix)-issue-\(index)",
                identifier: "\(identifierPrefix)-\(100 + index)",
                projectID: projectID,
                projectName: projectName
            )
        }
    }

    static func note(
        id: String,
        actorID: String,
        actor: String,
        type: String,
        category: InboxCategory = .issue,
        minutes: Int,
        title: String,
        body: String? = nil,
        parent: MessageBody? = nil,
        reaction: String? = nil,
        reactedTo: MessageBody? = nil,
        projectUpdate: String? = nil,
        issueID: String? = nil,
        identifier: String? = nil,
        projectID: String? = "atlas-sync",
        projectName: String? = "Atlas Sync",
        pullRequestID: String? = nil,
        commentID: String? = nil,
        url: URL? = nil,
        unread: Bool = true
    ) -> InboxItem {
        let person = Person(id: actorID, displayName: actor, avatarURL: nil)
        let createdAt = ago(minutes: minutes)
        let comment = body.map { MessageBody(author: person, body: $0, createdAt: createdAt) } ?? reactedTo
        let update = projectUpdate.map {
            MessageBody(author: Person(id: "sam", displayName: "Sam Okafor", avatarURL: nil), body: $0)
        }
        let detail = issueID.flatMap { details[$0] }
        return InboxItem(
            id: id,
            type: type,
            category: category,
            readAt: unread ? nil : ago(minutes: 1),
            createdAt: createdAt,
            actor: person,
            title: title,
            message: NotificationMessage(
                comment: comment,
                parentComment: parent,
                projectUpdate: update,
                reactionEmoji: reaction
            ),
            issueID: issueID,
            issueIdentifier: identifier,
            priority: issueID.map { _ in detail?.priority ?? 3 },
            priorityLabel: issueID.map { _ in detail?.priorityLabel ?? "Medium" },
            projectID: projectID,
            projectName: projectName,
            projectColor: projectID.flatMap { projectColors[$0] },
            projectIcon: projectID.flatMap { projectIcons[$0] },
            pullRequestID: pullRequestID,
            commentID: commentID,
            url: url ?? identifier.flatMap { URL(string: "https://linear.app/northwind/issue/\($0)") }
        )
    }

    static func ago(minutes: Int) -> Date {
        Date().addingTimeInterval(TimeInterval(-minutes * 60))
    }

    static func sampleURL(_ string: String) -> URL {
        guard let url = URL(string: string) else {
            preconditionFailure("Invalid sample URL \(string)")
        }
        return url
    }
}
