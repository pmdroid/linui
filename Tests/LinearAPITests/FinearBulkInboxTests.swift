import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Mark all as read, bulk archive with undo, and bulk unread against a running
/// pmdroid/finear, through the real client and the shared controller.
///
/// Off unless `LINUI_FINEAR_URL` names finear's GraphQL endpoint, for
/// example `http://127.0.0.1:4471/graphql`. Use a freshly seeded server: the
/// test changes the primary workspace's inbox. It needs finear's
/// `inboxNotificationUpdate`, `notificationArchiveAll` and `notificationUnarchive`.
@MainActor
@Suite(.enabled(if: finearEndpoint != nil))
struct FinearBulkInboxTests {
    @Test func markAllReadBulkArchiveUndoAndUnread() async throws {
        let endpoint = try #require(finearEndpoint)
        let transport = APIKeyTransport(key: "finear-fixture-primary-key")
        let client = LinearInboxClient(transport: transport, endpoint: endpoint)
        let controller = try await InboxController(
            items: client.fetchInbox().items,
            actions: LinearInboxActions(transport: transport, endpoint: endpoint)
        )
        // What finear holds now. The controller keeps confirmed changes on top
        // of the next polls, so the checks read the server directly.
        let server = { () async throws -> InboxOutline in
            let items = try await client.fetchInbox().items
            controller.applyPoll(items)
            return InboxOrganizer.outline(for: items)
        }

        // Mark all as read in one project; the other inboxes keep their unread rows.
        let project = try #require(controller.outline.projects.first { $0.unreadCount > 0 })
        let othersUnread = controller.outline.all.unreadCount - project.unreadCount
        await controller.markAllRead(in: project.id, filter: .all)?.value
        #expect(controller.failure == nil)
        var outline = try await server()
        #expect(outline.bucket(id: project.id)?.unreadCount == 0)
        #expect(outline.all.unreadCount == othersUnread)

        // Select one row from each of several inboxes and archive them together.
        let buckets = outline.projects + [outline.noProject].compactMap(\.self)
        let picked = Array(buckets.compactMap(\.items.first?.id).prefix(3))
        try #require(picked.count >= 2)
        await controller.archive(ids: picked)?.value
        #expect(controller.failure == nil)
        outline = try await server()
        #expect(picked.allSatisfy { id in !outline.all.items.contains { $0.id == id } })

        // Undo brings every row back.
        await controller.undoArchive()?.value
        #expect(controller.failure == nil)
        outline = try await server()
        #expect(picked.allSatisfy { id in outline.all.items.contains { $0.id == id } })

        // Mark a selection unread.
        let read = Array(outline.all.items.filter { !$0.isUnread }.prefix(2).map(\.id))
        try #require(!read.isEmpty)
        await controller.setRead(false, ids: read)?.value
        #expect(controller.failure == nil)
        outline = try await server()
        #expect(read.allSatisfy { id in outline.all.items.first { $0.id == id }?.isUnread == true })
    }
}

let finearEndpoint: URL? = ProcessInfo.processInfo.environment["LINUI_FINEAR_URL"]
    .flatMap(URL.init(string:))

/// Sends finear's fixture API key the way Linear takes a personal API key.
struct APIKeyTransport: HTTPTransport {
    var key: String
    var base = URLSessionTransport()

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue(key, forHTTPHeaderField: "Authorization")
        return try await base.send(request)
    }
}
