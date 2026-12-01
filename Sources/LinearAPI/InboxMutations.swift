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
        setRead(true, notificationIDs: notificationIDs)
    }

    /// Marks several rows unread in one request, the same way as `markRead`.
    public static func markUnread(notificationIDs: [String]) -> InboxMutationRequest {
        setRead(false, notificationIDs: notificationIDs)
    }

    static func setRead(_ read: Bool, notificationIDs: [String]) -> InboxMutationRequest {
        let operation = read ? "LinUIMarkRead" : "LinUIMarkUnread"
        let fields = notificationIDs.indices.map { index in
            "  \(setReadAlias(read, index)): inboxNotificationUpdate(id: $id\(index), input: { read: \(read) }) "
                + "{ success }"
        }
        return batch(operation, fields: fields, ids: notificationIDs)
    }

    /// Archives several notifications in one request, one aliased
    /// `notificationArchive` per id. Each archives one notification, like
    /// `archive(notificationID:)`.
    public static func archive(notificationIDs: [String]) -> InboxMutationRequest {
        let fields = notificationIDs.indices.map { index in
            "  \(archiveAlias(index)): notificationArchive(id: $id\(index)) { success entity { id } }"
        }
        return batch("LinUIArchive", fields: fields, ids: notificationIDs)
    }

    static func markReadAlias(_ index: Int) -> String {
        setReadAlias(true, index)
    }

    static func setReadAlias(_ read: Bool, _ index: Int) -> String {
        read ? "read\(index)" : "unread\(index)"
    }

    static func archiveAlias(_ index: Int) -> String {
        "archive\(index)"
    }

    /// A mutation with one `$idN: String!` variable per id.
    private static func batch(_ operation: String, fields: [String], ids: [String]) -> InboxMutationRequest {
        let parameters = ids.indices.map { "$id\($0): String!" }.joined(separator: ", ")
        let query = "mutation \(operation)(\(parameters)) {\n\(fields.joined(separator: "\n"))\n}"
        var variables: [String: GraphQLValue] = [:]
        for (index, id) in ids.enumerated() {
            variables["id\(index)"] = .string(id)
        }
        return InboxMutationRequest(operationName: operation, query: query, variables: variables)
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
        try decodeSetRead(true, data, count: count)
    }

    public static func decodeSetRead(_ read: Bool, _ data: Data, count: Int) throws {
        let payloads = try fields(SuccessPayload.self, from: data)
        let failed = (0 ..< count).filter { payloads[InboxMutation.setReadAlias(read, $0)]??.success != true }
        guard failed.isEmpty else {
            let state = read ? "read" : "unread"
            throw LinearDecodingError(message: failed.count == 1
                ? "Linear did not mark 1 notification as \(state)."
                : "Linear did not mark \(failed.count) notifications as \(state).")
        }
    }

    /// Every aliased `notificationArchive` must have succeeded. Returns the
    /// archived ids, falling back to the requested id when Linear leaves
    /// `entity` out.
    public static func decodeArchiveBatch(_ data: Data, ids: [String]) throws -> [String] {
        let payloads = try fields(ArchivePayload.self, from: data)
        var archived: [String] = []
        var failed = 0
        for (index, id) in ids.enumerated() {
            guard let payload = payloads[InboxMutation.archiveAlias(index)] ?? nil, payload.success else {
                failed += 1
                continue
            }
            archived.append(payload.entity?.id ?? id)
        }
        guard failed == 0 else {
            throw LinearDecodingError(message: failed == 1
                ? "Linear did not archive 1 notification."
                : "Linear did not archive \(failed) notifications.")
        }
        return archived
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

struct MutationEnvelope<T: Decodable>: Decodable {
    var data: [String: T?]?
    var errors: [MutationError]?
}

struct MutationError: Decodable {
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

struct SuccessPayload: Decodable {
    var success: Bool
}
