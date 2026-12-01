import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// An inbox mutation ready to POST to `LinearEndpoint.graphql`.
public struct InboxMutationRequest: Equatable, Sendable, Encodable {
    public var operationName: String
    public var query: String
    public var variables: [String: GraphQLValue]

    public init(operationName: String, query: String, variables: [String: GraphQLValue]) {
        self.operationName = operationName
        self.query = query
        self.variables = variables
    }

    /// The JSON body, with sorted keys so the bytes are stable.
    public func httpBody() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

public indirect enum GraphQLValue: Equatable, Sendable, Encodable {
    case string(String)
    case bool(Bool)
    case null
    case object([String: GraphQLValue])

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value):
            try container.encode(value)
        case let .bool(value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        case let .object(fields):
            try container.encode(fields)
        }
    }
}

/// Builds the inbox mutations. The documents are checked against Linear's published schema.
public enum InboxMutation {
    static let updateDocument = """
    mutation InboxNotificationUpdate($id: String!, $input: InboxNotificationUpdateInput!) {
      inboxNotificationUpdate(id: $id, input: $input) {
        success
        notification { id readAt snoozedUntilAt }
        updatedNotifications { id readAt snoozedUntilAt }
      }
    }
    """

    static let archiveDocument = """
    mutation NotificationArchive($id: String!) {
      notificationArchive(id: $id) {
        success
        entity { id archivedAt }
      }
    }
    """

    static let archiveAllDocument = """
    mutation NotificationArchiveAll($input: NotificationEntityInput!) {
      notificationArchiveAll(input: $input) {
        success
        notifications { id archivedAt }
      }
    }
    """

    /// Marks the notification's whole group read or unread.
    public static func setRead(_ read: Bool, notificationID: String) -> InboxMutationRequest {
        update(notificationID: notificationID, input: ["read": .bool(read)])
    }

    /// Snoozes the notification's whole group. `nil` unsnoozes it.
    public static func snooze(notificationID: String, until: Date?) -> InboxMutationRequest {
        update(
            notificationID: notificationID,
            input: ["snoozedUntilAt": until.map { .string(LinearDate.format($0)) } ?? .null]
        )
    }

    /// Archives one notification. The rest of its group stays.
    public static func archive(notificationID: String) -> InboxMutationRequest {
        InboxMutationRequest(
            operationName: "NotificationArchive",
            query: archiveDocument,
            variables: ["id": .string(notificationID)]
        )
    }

    /// Archives every notification about an issue.
    public static func archiveAll(issueID: String) -> InboxMutationRequest {
        InboxMutationRequest(
            operationName: "NotificationArchiveAll",
            query: archiveAllDocument,
            variables: ["input": .object(["issueId": .string(issueID)])]
        )
    }

    /// Unarchives several notifications in one request, one aliased field per id.
    public static func unarchive(notificationIDs: [String]) -> InboxMutationRequest {
        let indices = notificationIDs.indices
        let parameters = indices.map { "$id\($0): String!" }.joined(separator: ", ")
        let fields = indices.map { index in
            "  \(unarchiveAlias(index)): notificationUnarchive(id: $id\(index)) { success }"
        }
        let query = "mutation NotificationUnarchive(\(parameters)) {\n\(fields.joined(separator: "\n"))\n}"
        var variables: [String: GraphQLValue] = [:]
        for (index, id) in notificationIDs.enumerated() {
            variables["id\(index)"] = .string(id)
        }
        return InboxMutationRequest(
            operationName: "NotificationUnarchive",
            query: query,
            variables: variables
        )
    }

    static func unarchiveAlias(_ index: Int) -> String {
        "unarchive\(index)"
    }

    /// Marks several rows read in one request. Linear has no inbox-wide mark-read
    /// (`notificationMarkReadAll` is scoped to one entity), so each row gets an
    /// aliased `inboxNotificationUpdate`, which marks the row's whole group read.
    public static func markRead(notificationIDs: [String]) -> InboxMutationRequest {
        let indices = notificationIDs.indices
        let parameters = indices.map { "$id\($0): String!" }.joined(separator: ", ")
        let fields = indices.map { index in
            "  \(markReadAlias(index)): inboxNotificationUpdate(id: $id\(index), input: { read: true }) { success }"
        }
        let query = "mutation LinUIMarkRead(\(parameters)) {\n\(fields.joined(separator: "\n"))\n}"
        var variables: [String: GraphQLValue] = [:]
        for (index, id) in notificationIDs.enumerated() {
            variables["id\(index)"] = .string(id)
        }
        return InboxMutationRequest(operationName: "LinUIMarkRead", query: query, variables: variables)
    }

    static func markReadAlias(_ index: Int) -> String {
        "read\(index)"
    }

    private static func update(
        notificationID: String,
        input: [String: GraphQLValue]
    ) -> InboxMutationRequest {
        InboxMutationRequest(
            operationName: "InboxNotificationUpdate",
            query: updateDocument,
            variables: ["id": .string(notificationID), "input": .object(input)]
        )
    }
}

/// Read and snooze state of one notification after an update.
public struct InboxNotificationState: Equatable, Sendable {
    public var id: String
    public var readAt: Date?
    public var snoozedUntilAt: Date?

    public init(id: String, readAt: Date?, snoozedUntilAt: Date?) {
        self.id = id
        self.readAt = readAt
        self.snoozedUntilAt = snoozedUntilAt
    }
}

/// Reads mutation responses. A GraphQL error, a missing payload, or `success: false` throws.
public enum InboxMutationDecoder {
    /// Every notification the update changed, the requested one first.
    public static func decodeUpdate(_ data: Data) throws -> [InboxNotificationState] {
        let payload = try field(UpdatePayload.self, "inboxNotificationUpdate", from: data)
        try requireSuccess(payload.success)
        var states = [payload.notification.state]
        for updated in payload.updatedNotifications where updated.id != payload.notification.id {
            states.append(updated.state)
        }
        return states
    }

    /// The archived notification id.
    public static func decodeArchive(_ data: Data) throws -> [String] {
        let payload = try field(ArchivePayload.self, "notificationArchive", from: data)
        try requireSuccess(payload.success)
        return payload.entity.map { [$0.id] } ?? []
    }

    /// The archived notification ids.
    public static func decodeArchiveAll(_ data: Data) throws -> [String] {
        let payload = try field(BatchPayload.self, "notificationArchiveAll", from: data)
        try requireSuccess(payload.success)
        return payload.notifications.map(\.id)
    }

    public static func decodeUnarchive(_ data: Data, count: Int) throws {
        let payloads = try fields(SuccessPayload.self, from: data)
        for index in 0 ..< count {
            guard let payload = payloads[InboxMutation.unarchiveAlias(index)] ?? nil else {
                throw LinearDecodingError(message: "Response did not include notificationUnarchive.")
            }
            try requireSuccess(payload.success)
        }
    }

    /// Every aliased `inboxNotificationUpdate` must have succeeded.
    public static func decodeMarkRead(_ data: Data, count: Int) throws {
        let payloads = try fields(SuccessPayload.self, from: data)
        let failed = (0 ..< count).filter { payloads[InboxMutation.markReadAlias($0)]??.success != true }
        guard failed.isEmpty else {
            throw LinearDecodingError(message: failed.count == 1
                ? "Linear did not mark 1 notification as read."
                : "Linear did not mark \(failed.count) notifications as read.")
        }
    }

    private static func field<T: Decodable>(_: T.Type, _ name: String, from data: Data) throws -> T {
        guard let value = try fields(T.self, from: data)[name] ?? nil else {
            throw LinearDecodingError(message: "Response did not include \(name).")
        }
        return value
    }

    private static func fields<T: Decodable>(_: T.Type, from data: Data) throws -> [String: T?] {
        let envelope: MutationEnvelope<T>
        do {
            envelope = try LinearJSON.makeDecoder().decode(MutationEnvelope<T>.self, from: data)
        } catch {
            throw LinearDecodingError(message: "Could not read Linear’s response.")
        }
        if let message = envelope.errors?.first?.message, !message.isEmpty {
            throw LinearDecodingError(message: message)
        }
        return envelope.data ?? [:]
    }

    private static func requireSuccess(_ success: Bool) throws {
        guard success else {
            throw LinearDecodingError(message: "Linear did not apply the change.")
        }
    }
}

/// Sends inbox actions to Linear.
///
/// Pass an `AuthorizedTransport` so requests carry the bearer token. HTTP 429 or a
/// `RATELIMITED` GraphQL error, another HTTP error, a GraphQL error, or
/// `success: false` all throw, which rolls the optimistic change back.
public struct LinearInboxActions: InboxActionPerforming {
    private let transport: any HTTPTransport
    private let endpoint: URL

    public init(transport: any HTTPTransport, endpoint: URL = LinearEndpoint.graphql) {
        self.transport = transport
        self.endpoint = endpoint
    }

    public func setRead(_ read: Bool, notificationID: String) async throws {
        let data = try await send(InboxMutation.setRead(read, notificationID: notificationID))
        _ = try InboxMutationDecoder.decodeUpdate(data)
    }

    public func snooze(notificationID: String, until: Date) async throws {
        let data = try await send(InboxMutation.snooze(notificationID: notificationID, until: until))
        _ = try InboxMutationDecoder.decodeUpdate(data)
    }

    public func archive(notificationID: String) async throws -> [String] {
        let data = try await send(InboxMutation.archive(notificationID: notificationID))
        let archived = try InboxMutationDecoder.decodeArchive(data)
        return archived.isEmpty ? [notificationID] : archived
    }

    public func archiveAll(issueID: String) async throws -> [String] {
        let data = try await send(InboxMutation.archiveAll(issueID: issueID))
        return try InboxMutationDecoder.decodeArchiveAll(data)
    }

    public func unarchive(notificationIDs: [String]) async throws {
        guard !notificationIDs.isEmpty else {
            return
        }
        let data = try await send(InboxMutation.unarchive(notificationIDs: notificationIDs))
        try InboxMutationDecoder.decodeUnarchive(data, count: notificationIDs.count)
    }

    /// Rows per "Mark all read" request: one inbox page.
    static let markReadBatchSize = 50

    public func markRead(notificationIDs: [String]) async throws {
        var seen = Set<String>()
        let unique = notificationIDs.filter { seen.insert($0).inserted }
        var start = unique.startIndex
        while start < unique.endIndex {
            let end = min(start + Self.markReadBatchSize, unique.endIndex)
            let batch = Array(unique[start ..< end])
            let data = try await send(InboxMutation.markRead(notificationIDs: batch))
            try InboxMutationDecoder.decodeMarkRead(data, count: batch.count)
            start = end
        }
    }

    func makeRequest(_ mutation: InboxMutationRequest) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try mutation.httpBody()
        return request
    }

    private func send(_ mutation: InboxMutationRequest) async throws -> Data {
        let (data, response) = try await transport.send(makeRequest(mutation))
        if response.statusCode == 429 || LinearInboxClient.isRateLimited(data) {
            throw LinearHTTPError(
                statusCode: 429,
                message: "Linear is rate limiting requests. Try again in a minute."
            )
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            let envelope = try? JSONDecoder().decode(MutationEnvelope<SuccessPayload>.self, from: data)
            let message = envelope?.errors?.first.map(\.message).flatMap { $0.isEmpty ? nil : $0 }
            throw LinearHTTPError(
                statusCode: response.statusCode,
                message: message ?? "Linear answered HTTP \(response.statusCode)."
            )
        }
        return data
    }
}

private struct MutationEnvelope<T: Decodable>: Decodable {
    var data: [String: T?]?
    var errors: [MutationError]?
}

private struct MutationError: Decodable {
    var message: String
}

private struct WireNotificationState: Decodable {
    var id: String
    var readAt: Date?
    var snoozedUntilAt: Date?

    var state: InboxNotificationState {
        InboxNotificationState(id: id, readAt: readAt, snoozedUntilAt: snoozedUntilAt)
    }
}

private struct UpdatePayload: Decodable {
    var success: Bool
    var notification: WireNotificationState
    var updatedNotifications: [WireNotificationState]
}

private struct WireArchivedNotification: Decodable {
    var id: String
}

private struct ArchivePayload: Decodable {
    var success: Bool
    var entity: WireArchivedNotification?
}

private struct BatchPayload: Decodable {
    var success: Bool
    var notifications: [WireArchivedNotification]
}

private struct SuccessPayload: Decodable {
    var success: Bool
}
