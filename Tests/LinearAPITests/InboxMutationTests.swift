import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct InboxMutationRequestTests {
    @Test func markReadSendsAGroupLevelInboxUpdate() throws {
        let request = InboxMutation.setRead(true, notificationID: "n-1")
        #expect(request.operationName == "InboxNotificationUpdate")
        #expect(request.query.contains("inboxNotificationUpdate(id: $id, input: $input)"))
        let query = try quoted(request.query)
        #expect(try body(request) == """
        {"operationName":"InboxNotificationUpdate","query":\(query),\
        "variables":{"id":"n-1","input":{"read":true}}}
        """)
    }

    @Test func markUnreadSendsReadFalse() {
        let request = InboxMutation.setRead(false, notificationID: "n-1")
        #expect(request.variables["input"] == .object(["read": .bool(false)]))
    }

    @Test func snoozeSendsAUTCDateTimeAndNilUnsnoozes() throws {
        let until = Date(timeIntervalSince1970: 1_796_115_600.25)
        let snooze = InboxMutation.snooze(notificationID: "n-1", until: until)
        #expect(snooze.variables["input"] == .object(["snoozedUntilAt": .string("2026-12-01T09:00:00.250Z")]))

        let unsnooze = InboxMutation.snooze(notificationID: "n-1", until: nil)
        #expect(unsnooze.variables["input"] == .object(["snoozedUntilAt": .null]))
        #expect(try body(unsnooze).contains(#""input":{"snoozedUntilAt":null}"#))
    }

    /// A row archives its whole group by the representative's id, like
    /// "archive all for this issue" does by issue id (PAS-3072).
    @Test func archiveAndArchiveAllArchiveWholeGroups() {
        let archive = InboxMutation.archive(notificationID: "n-1")
        #expect(archive.operationName == "NotificationArchiveAll")
        #expect(archive.query.contains("notificationArchiveAll(input: $input)"))
        #expect(!archive.query.contains("notificationArchive("))
        #expect(archive.variables == ["input": .object(["id": .string("n-1")])])

        let archiveAll = InboxMutation.archiveAll(issueID: "issue-1")
        #expect(archiveAll.query.contains("notificationArchiveAll(input: $input)"))
        #expect(archiveAll.variables == ["input": .object(["issueId": .string("issue-1")])])
    }

    @Test func unarchiveBatchesOneAliasPerID() {
        let request = InboxMutation.unarchive(notificationIDs: ["a", "b"])
        #expect(request.query == """
        mutation NotificationUnarchive($id0: String!, $id1: String!) {
          unarchive0: notificationUnarchive(id: $id0) { success }
          unarchive1: notificationUnarchive(id: $id1) { success }
        }
        """)
        #expect(request.variables == ["id0": .string("a"), "id1": .string("b")])
    }

    private func body(_ request: InboxMutationRequest) throws -> String {
        try #require(String(bytes: request.httpBody(), encoding: .utf8))
    }

    private func quoted(_ text: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try #require(String(bytes: encoder.encode(text), encoding: .utf8))
    }
}

struct InboxMutationDecoderTests {
    @Test func updateReturnsTheRequestedNotificationAndItsGroup() throws {
        let states = try InboxMutationDecoder.decodeUpdate(json("""
        {"data":{"inboxNotificationUpdate":{"success":true,
          "notification":{"id":"n-1","readAt":"2026-12-01T09:00:00.000Z","snoozedUntilAt":null},
          "updatedNotifications":[
            {"id":"n-1","readAt":"2026-12-01T09:00:00.000Z","snoozedUntilAt":null},
            {"id":"n-2","readAt":"2026-12-01T09:00:00Z","snoozedUntilAt":null}
          ]}}}
        """))
        #expect(states.map(\.id) == ["n-1", "n-2"])
        #expect(states.allSatisfy { $0.readAt?.timeIntervalSince1970 == 1_796_115_600 })
    }

    @Test func graphQLErrorsAndUnsuccessfulPayloadsThrow() {
        #expect(throws: LinearDecodingError(message: "Entity not found")) {
            try InboxMutationDecoder
                .decodeUpdate(json(#"{"data":null,"errors":[{"message":"Entity not found"}]}"#))
        }
        #expect(throws: LinearDecodingError(message: "Linear did not apply the change.")) {
            try InboxMutationDecoder.decodeArchiveAll(
                json(#"{"data":{"notificationArchiveAll":{"success":false,"notifications":[]}}}"#)
            )
        }
        #expect(throws: LinearDecodingError(message: "Response did not include notificationArchiveAll.")) {
            try InboxMutationDecoder.decodeArchiveAll(json(#"{"data":{"notificationArchiveAll":null}}"#))
        }
        #expect(throws: LinearDecodingError(message: "Could not read Linear’s response.")) {
            try InboxMutationDecoder.decodeArchiveAll(json("<html>"))
        }
    }

    @Test func archivePayloadsReturnTheArchivedIDs() throws {
        #expect(try InboxMutationDecoder.decodeArchiveAll(json("""
        {"data":{"notificationArchiveAll":{"success":true,"notifications":[{"id":"n-1"},{"id":"n-2"}]}}}
        """)) == ["n-1", "n-2"])
    }

    @Test func unarchiveNeedsEveryAliasToSucceed() throws {
        try InboxMutationDecoder.decodeUnarchive(json("""
        {"data":{"unarchive0":{"success":true},"unarchive1":{"success":true}}}
        """), count: 2)
        #expect(throws: LinearDecodingError.self) {
            try InboxMutationDecoder.decodeUnarchive(json("""
            {"data":{"unarchive0":{"success":true}}}
            """), count: 2)
        }
    }

    @Test func decodingErrorsCarryTheirMessageForTheUI() {
        let error: any Error = LinearDecodingError(message: "Entity not found")
        #expect((error as? LocalizedError)?.errorDescription == "Entity not found")
    }
}

struct LinearInboxActionsTests {
    @Test func actionsSendTheMutationAndCheckTheAnswer() async throws {
        let transport = StubTransport(responses: [
            (
                200,
                #"{"data":{"inboxNotificationUpdate":"#
                    + #"{"success":true,"notification":{"id":"n-1"},"updatedNotifications":[]}}}"#
            ),
            (
                200,
                #"{"data":{"notificationArchiveAll":{"success":true,"notifications":[{"id":"n-1"},{"id":"n-2"}]}}}"#
            ),
            (200, #"{"data":{"unarchive0":{"success":true},"unarchive1":{"success":true}}}"#),
            (200, #"{"data":null,"errors":[{"message":"Entity not found"}]}"#),
        ])
        let actions = LinearInboxActions(transport: transport)

        try await actions.setRead(true, notificationID: "n-1")
        let archived = try await actions.archiveAll(issueID: "issue-1")
        try await actions.unarchive(notificationIDs: archived)
        await #expect(throws: LinearDecodingError(message: "Entity not found")) {
            try await actions.archive(notificationID: "n-3")
        }

        let requests = await transport.requests
        #expect(requests.allSatisfy { $0.httpMethod == "POST" && $0.url == LinearEndpoint.graphql })
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Content-Type") == "application/json" })
        let operations = try requests.map { request in
            let body = try #require(request.httpBody)
            let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            return object["operationName"] as? String
        }
        #expect(operations == [
            "InboxNotificationUpdate",
            "NotificationArchiveAll",
            "NotificationUnarchive",
            "NotificationArchiveAll",
        ])
    }

    @Test func rateLimitsAndHTTPErrorsThrowReadableErrors() async {
        let transport = StubTransport(responses: [
            (429, "{}"),
            (400, #"{"errors":[{"message":"Rate limited","extensions":{"code":"RATELIMITED"}}]}"#),
            (500, #"{"errors":[{"message":"Internal error"}]}"#),
            (502, "<html>"),
        ])
        let actions = LinearInboxActions(transport: transport)
        let limited = LinearHTTPError(
            statusCode: 429,
            message: "Linear is rate limiting requests. Try again in a minute."
        )
        await #expect(throws: limited) {
            try await actions.setRead(true, notificationID: "n-1")
        }
        await #expect(throws: limited) {
            try await actions.snooze(notificationID: "n-1", until: Date(timeIntervalSince1970: 1_796_115_600))
        }
        await #expect(throws: LinearHTTPError(statusCode: 500, message: "Internal error")) {
            try await actions.archive(notificationID: "n-1")
        }
        await #expect(throws: LinearHTTPError(statusCode: 502, message: "Linear answered HTTP 502.")) {
            _ = try await actions.archiveAll(issueID: "issue-1")
        }
    }

    /// Undo has to unarchive the whole group, not just the row's id.
    @Test func archivingARowReturnsItsWholeGroup() async throws {
        let transport = StubTransport(responses: [
            (
                200,
                #"{"data":{"notificationArchiveAll":{"success":true,"notifications":[{"id":"n-1"},{"id":"n-0"}]}}}"#
            ),
            (200, #"{"data":{"notificationArchiveAll":{"success":true,"notifications":[]}}}"#),
        ])
        let actions = LinearInboxActions(transport: transport)
        #expect(try await actions.archive(notificationID: "n-1") == ["n-1", "n-0"])
        #expect(try await actions.archive(notificationID: "n-5") == ["n-5"])
    }

    @Test func unarchivingNothingSendsNothing() async throws {
        let transport = StubTransport(responses: [])
        try await LinearInboxActions(transport: transport).unarchive(notificationIDs: [])
        #expect(await transport.requests.isEmpty)
    }
}

private actor StubTransport: HTTPTransport {
    private(set) var requests: [URLRequest] = []
    private var responses: [(status: Int, body: String)]

    init(responses: [(status: Int, body: String)]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let next = responses.removeFirst()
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

private func json(_ text: String) -> Data {
    Data(text.utf8)
}
