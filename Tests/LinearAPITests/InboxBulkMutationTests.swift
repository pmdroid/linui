import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Bulk "Mark as unread" and "Archive" for a multi-selection: one aliased
/// field per row, 50 rows per request (PAS-3060).
struct InboxBulkMutationTests {
    @Test func markUnreadSendsReadFalseForEachRow() {
        let request = InboxMutation.markUnread(notificationIDs: ["n-a", "n-b"])
        #expect(request.operationName == "LinUIMarkUnread")
        #expect(request.variables == ["id0": .string("n-a"), "id1": .string("n-b")])
        #expect(request.query == """
        mutation LinUIMarkUnread($id0: String!, $id1: String!) {
          unread0: inboxNotificationUpdate(id: $id0, input: { read: false }) { success }
          unread1: inboxNotificationUpdate(id: $id1, input: { read: false }) { success }
        }
        """)
    }

    /// A row is a group of notifications, and `notificationArchive` would
    /// archive only its representative (PAS-3072).
    @Test func archiveSendsOneGroupArchivePerRow() {
        let request = InboxMutation.archive(notificationIDs: ["n-a", "n-b"])
        #expect(request.operationName == "LinUIArchive")
        #expect(request.query == """
        mutation LinUIArchive($id0: String!, $id1: String!) {
          archive0: notificationArchiveAll(input: { id: $id0 }) { success notifications { id } }
          archive1: notificationArchiveAll(input: { id: $id1 }) { success notifications { id } }
        }
        """)
    }

    @Test func markUnreadBatchesAndChecksEveryAlias() async throws {
        let ids = (0 ..< 60).map { "n\($0)" }
        let transport = BulkTransport(replies: [
            Self.success("unread", count: 50),
            Self.success("unread", count: 10),
        ])
        try await LinearInboxActions(transport: transport).markUnread(notificationIDs: ids)
        let operations = try await transport.requests.map { try operation(of: $0) }
        #expect(operations == ["LinUIMarkUnread", "LinUIMarkUnread"])

        let failing = BulkTransport(replies: [(200, #"{"data":{"unread0":{"success":true}}}"#)])
        await #expect(throws: LinearDecodingError(message: "Linear did not mark 1 notification as unread.")) {
            try await LinearInboxActions(transport: failing).markUnread(notificationIDs: ["a", "b"])
        }
    }

    @Test func archiveReturnsTheArchivedIDs() async throws {
        let body = #"""
        {"data":{"archive0":{"success":true,"notifications":[{"id":"n-a"},{"id":"n-a2"}]},
        "archive1":{"success":true,"notifications":[]}}}
        """#
        let transport = BulkTransport(replies: [(200, body)])
        let archived = try await LinearInboxActions(transport: transport)
            .archive(notificationIDs: ["n-a", "n-b", "n-a"])
        // Every notification of each group, so undo unarchives all of them.
        #expect(archived == ["n-a", "n-a2", "n-b"])
        #expect(await transport.requests.count == 1)
    }

    @Test func aFailedArchiveAliasThrows() async {
        let body = #"""
        {"data":{"archive0":{"success":true,"notifications":[{"id":"a"}]},
        "archive1":{"success":false,"notifications":[]}}}
        """#
        let transport = BulkTransport(replies: [(200, body)])
        await #expect(throws: LinearDecodingError(message: "Linear did not archive 1 notification.")) {
            _ = try await LinearInboxActions(transport: transport).archive(notificationIDs: ["a", "b"])
        }
    }

    @Test func noRowsSendNothing() async throws {
        let transport = BulkTransport(replies: [])
        let actions = LinearInboxActions(transport: transport)
        try await actions.markUnread(notificationIDs: [])
        #expect(try await actions.archive(notificationIDs: []).isEmpty)
        #expect(await transport.requests.isEmpty)
    }

    private static func success(_ prefix: String, count: Int) -> (status: Int, body: String) {
        let fields = (0 ..< count).map { #""\#(prefix)\#($0)":{"success":true}"# }.joined(separator: ",")
        return (200, #"{"data":{\#(fields)}}"#)
    }

    private func operation(of request: URLRequest) throws -> String {
        let data = try #require(request.httpBody)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(object["operationName"] as? String)
    }
}

private actor BulkTransport: HTTPTransport {
    private(set) var requests: [URLRequest] = []
    private var replies: [(status: Int, body: String)]

    init(replies: [(status: Int, body: String)]) {
        self.replies = replies
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !replies.isEmpty else {
            throw URLError(.cannotConnectToHost)
        }
        let next = replies.removeFirst()
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: next.status,
                  httpVersion: "HTTP/1.1",
                  headerFields: [:]
              )
        else {
            throw URLError(.badURL)
        }
        return (Data(next.body.utf8), response)
    }
}
