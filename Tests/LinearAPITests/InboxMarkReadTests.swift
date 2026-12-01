import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// "Mark all read" from the menu bar: one batched request per 50 rows.
struct InboxMarkReadTests {
    @Test func buildsOneAliasedInboxNotificationUpdatePerRow() {
        let request = InboxMutation.markRead(notificationIDs: ["n-a", "n-b", "n-c"])
        #expect(request.operationName == "LinUIMarkRead")
        #expect(request.variables == ["id0": .string("n-a"), "id1": .string("n-b"), "id2": .string("n-c")])
        #expect(request.query == """
        mutation LinUIMarkRead($id0: String!, $id1: String!, $id2: String!) {
          read0: inboxNotificationUpdate(id: $id0, input: { read: true }) { success }
          read1: inboxNotificationUpdate(id: $id1, input: { read: true }) { success }
          read2: inboxNotificationUpdate(id: $id2, input: { read: true }) { success }
        }
        """)
    }

    @Test func sendsOneRequestForAFewRows() async throws {
        let transport = MarkReadTransport(replies: [Self.success(count: 2)])
        try await LinearInboxActions(transport: transport).markRead(notificationIDs: ["n-a", "n-b"])

        let requests = await transport.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url == LinearEndpoint.graphql)
        #expect(try variables(of: request) == ["id0": "n-a", "id1": "n-b"])
    }

    @Test func largeInboxesAreSentInBatchesOf50WithoutDuplicates() async throws {
        let ids = (0 ..< 120).map { "n\($0)" }
        let transport = MarkReadTransport(replies: [
            Self.success(count: 50),
            Self.success(count: 50),
            Self.success(count: 20),
        ])
        try await LinearInboxActions(transport: transport).markRead(notificationIDs: ids + ["n0", "n1"])

        let sizes = try await transport.requests.map { try variables(of: $0).count }
        #expect(sizes == [50, 50, 20])
    }

    @Test func noRowsSendsNothing() async throws {
        let transport = MarkReadTransport(replies: [])
        try await LinearInboxActions(transport: transport).markRead(notificationIDs: [])
        #expect(await transport.requests.isEmpty)
    }

    @Test func aGraphQLErrorUsesLinearsMessage() async {
        let body = #"""
        {"data":{"read0":{"success":true},"read1":null},
        "errors":[{"message":"Entity not found: Notification","path":["read1"]}]}
        """#
        let actions = LinearInboxActions(transport: MarkReadTransport(replies: [(200, body)]))
        await #expect(throws: LinearDecodingError(message: "Entity not found: Notification")) {
            try await actions.markRead(notificationIDs: ["a", "b"])
        }
    }

    @Test func unsuccessfulOrMissingAliasesAreCounted() async {
        let one = MarkReadTransport(replies: [(200, #"{"data":{"read0":{"success":true}}}"#)])
        await #expect(throws: LinearDecodingError(message: "Linear did not mark 1 notification as read.")) {
            try await LinearInboxActions(transport: one).markRead(notificationIDs: ["a", "b"])
        }
        let two = MarkReadTransport(replies: [(200, #"{"data":{"read0":{"success":false},"read1":null}}"#)])
        await #expect(throws: LinearDecodingError(message: "Linear did not mark 2 notifications as read.")) {
            try await LinearInboxActions(transport: two).markRead(notificationIDs: ["a", "b"])
        }
    }

    @Test func rateLimitStopsTheRemainingBatches() async {
        let ids = (0 ..< 60).map { "n\($0)" }
        let transport = MarkReadTransport(replies: [
            (400, #"{"errors":[{"message":"Rate limited","extensions":{"code":"RATELIMITED"}}]}"#),
        ])
        let limited = LinearHTTPError(
            statusCode: 429,
            message: "Linear is rate limiting requests. Try again in a minute."
        )
        await #expect(throws: limited) {
            try await LinearInboxActions(transport: transport).markRead(notificationIDs: ids)
        }
        #expect(await transport.requests.count == 1)
    }

    private static func success(count: Int) -> (status: Int, body: String) {
        let fields = (0 ..< count).map { #""read\#($0)":{"success":true}"# }.joined(separator: ",")
        return (200, #"{"data":{\#(fields)}}"#)
    }

    private func variables(of request: URLRequest) throws -> [String: String] {
        let data = try #require(request.httpBody)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(object["variables"] as? [String: String])
    }
}

private actor MarkReadTransport: HTTPTransport {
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
