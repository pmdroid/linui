import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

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
        let archived = try InboxMutationDecoder.decodeArchiveAll(data)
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

    /// Rows per batched request: one inbox page.
    static let markReadBatchSize = 50

    public func markRead(notificationIDs: [String]) async throws {
        try await setRead(true, notificationIDs: notificationIDs)
    }

    public func markUnread(notificationIDs: [String]) async throws {
        try await setRead(false, notificationIDs: notificationIDs)
    }

    /// Archives the rows' groups in batches of 50 aliased `notificationArchiveAll` fields.
    /// A failed batch throws; the batches before it stay archived, and the
    /// controller puts every row back until the next poll shows them.
    public func archive(notificationIDs: [String]) async throws -> [String] {
        var archived: [String] = []
        for batch in Self.batches(notificationIDs) {
            let data = try await send(InboxMutation.archive(notificationIDs: batch))
            archived += try InboxMutationDecoder.decodeArchiveBatch(data, ids: batch)
        }
        return archived
    }

    private func setRead(_ read: Bool, notificationIDs: [String]) async throws {
        for batch in Self.batches(notificationIDs) {
            let data = try await send(InboxMutation.setRead(read, notificationIDs: batch))
            try InboxMutationDecoder.decodeSetRead(read, data, count: batch.count)
        }
    }

    /// Unique ids in their first order, cut into requests of `markReadBatchSize`.
    static func batches(_ ids: [String]) -> [[String]] {
        var seen = Set<String>()
        let unique = ids.filter { seen.insert($0).inserted }
        return stride(from: 0, to: unique.count, by: markReadBatchSize).map { start in
            Array(unique[start ..< min(start + markReadBatchSize, unique.count)])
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
