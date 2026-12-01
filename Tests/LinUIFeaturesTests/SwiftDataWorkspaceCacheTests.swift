import Foundation
import LinUICore
import LinUIFeatures
import Testing

/// Runs the real SwiftData store against a temporary directory. macOS only,
/// like the rest of LinUIFeatures.
struct SwiftDataWorkspaceCacheTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aNewProcessReadsTheLastInboxAndOpenedIssues() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstRun = WorkspaceCacheSync(
            cache: SwiftDataWorkspaceCache(directory: directory),
            now: { [now] in now }
        )
        #expect(await firstRun.restore() == nil)
        await firstRun.setViewer("u-1")
        await firstRun.record(items: [row("a", issueID: "issue-1"), row("b", minutesAgo: 3)])
        await firstRun.recordIssue(issue("issue-1"))
        #expect(await firstRun.lastError == nil)

        // A fresh store object on the same files stands in for a cold launch.
        let secondRun = WorkspaceCacheSync(cache: SwiftDataWorkspaceCache(directory: directory))
        let restored = try #require(await secondRun.restore())
        #expect(restored.ownerID == "u-1")
        #expect(restored.items.map(\.id) == ["a", "b"])
        #expect(restored.items.first == row("a", issueID: "issue-1"))
        #expect(restored.issues["issue-1"] == issue("issue-1"))
        #expect(restored.buckets.map(\.key) == ["all", "noProject"])
    }

    @Test func reconcileUpdatesAndRemovesRows() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = SwiftDataWorkspaceCache(directory: directory)
        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        _ = await sync.restore()
        await sync.record(
            items: [row("a", issueID: "issue-1"), row("b", issueID: "issue-2")]
        )
        await sync.recordIssue(issue("issue-1"))
        await sync.recordIssue(issue("issue-2"))

        var read = row("a", issueID: "issue-1")
        read.readAt = now
        var snoozed = row("c")
        snoozed.snoozedUntilAt = now.addingTimeInterval(3600)
        await sync.record(items: [read, snoozed, row("d", minutesAgo: 0)])
        #expect(await sync.lastError == nil)

        // Updating an opened issue replaces its comments.
        var edited = issue("issue-1")
        edited.comments.removeLast()
        edited.title = "Renamed"
        await sync.recordIssue(edited)

        let stored = try #require(try await cache.load())
        #expect(stored.items.map(\.id) == ["d", "a"])
        #expect(stored.items.last?.readAt == now)
        #expect(stored.issues.keys.sorted() == ["issue-1"])
        #expect(stored.issues["issue-1"] == edited)
    }

    @Test func wipeLeavesNoFilesBehind() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = SwiftDataWorkspaceCache(directory: directory)
        let sync = WorkspaceCacheSync(cache: cache, now: { [now] in now })
        _ = await sync.restore()
        await sync.record(items: [row("a", issueID: "issue-1")])
        await sync.recordIssue(issue("issue-1"))
        #expect(FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))

        await sync.wipe()
        #expect(await sync.lastError == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))
        #expect(try await cache.load() == nil)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "LinUIWorkspaceCacheTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func row(_ id: String, issueID: String? = nil, minutesAgo: Double = 1) -> InboxItem {
        InboxItem(
            id: id,
            type: "issueComment",
            category: .issue,
            createdAt: now.addingTimeInterval(-minutesAgo * 60),
            actor: Person(id: "maya", displayName: "Maya Chen", avatarURL: nil),
            title: "Row \(id)",
            message: NotificationMessage(comment: MessageBody(body: "Body \(id)")),
            issueID: issueID
        )
    }

    private func issue(_ id: String) -> IssueDetail {
        let author = Person(id: "maya", displayName: "Maya Chen", avatarURL: nil)
        return IssueDetail(
            id: id,
            identifier: "ARC-1",
            title: "Issue \(id)",
            url: URL(string: "https://linear.app/northwind/issue/\(id)")!,
            descriptionText: "Steps",
            priorityLabel: nil,
            dueDate: nil,
            stateName: "Todo",
            stateType: "unstarted",
            stateColor: "#e2e2e2",
            assignee: nil,
            labels: [IssueLabel(name: "Bug", color: "#eb5757")],
            projectName: nil,
            teamKey: "ARC",
            comments: [
                IssueComment(
                    id: "\(id)-c1",
                    body: "First",
                    createdAt: now.addingTimeInterval(-600),
                    url: nil,
                    parentID: nil,
                    author: author
                ),
                IssueComment(
                    id: "\(id)-c2",
                    body: "Reply",
                    createdAt: now.addingTimeInterval(-300),
                    url: nil,
                    parentID: "\(id)-c1",
                    author: author
                ),
            ]
        )
    }
}
