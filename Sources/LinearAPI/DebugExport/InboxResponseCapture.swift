import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// One inbox HTTP response, body exactly as received.
public struct CapturedInboxResponse: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable, Codable {
        /// Kept by `InboxResponseCapture` during a poll.
        case capture
        /// Fetched again for a debug export.
        case refetch
    }

    public var source: Source
    public var capturedAt: Date
    /// The GraphQL operation name, such as `LinUIInbox`.
    public var operation: String
    /// The request's `after` cursor; nil for the first page.
    public var cursor: String?
    public var statusCode: Int
    /// Request headers as the client built them. The bearer token is added
    /// later by `AuthorizedTransport`, but exports redact them anyway.
    public var requestHeaders: [String: String]
    public var responseHeaders: [String: String]
    public var body: Data

    public init(
        source: Source,
        capturedAt: Date,
        operation: String,
        cursor: String?,
        statusCode: Int,
        requestHeaders: [String: String] = [:],
        responseHeaders: [String: String] = [:],
        body: Data
    ) {
        self.source = source
        self.capturedAt = capturedAt
        self.operation = operation
        self.cursor = cursor
        self.statusCode = statusCode
        self.requestHeaders = requestHeaders
        self.responseHeaders = responseHeaders
        self.body = body
    }
}

/// The last inbox responses, in memory, for debug exports.
///
/// Only Settings › Developer turns it on. While it is off, `record` keeps
/// nothing, and turning it off drops what was kept, so ordinary use never
/// holds raw inbox JSON. Nothing is written to disk.
public actor InboxResponseCapture {
    public static let defaultCapacity = 20

    public let capacity: Int
    public private(set) var isEnabled: Bool
    /// Oldest first.
    public private(set) var responses: [CapturedInboxResponse] = []

    public init(capacity: Int = InboxResponseCapture.defaultCapacity, isEnabled: Bool = false) {
        self.capacity = max(1, capacity)
        self.isEnabled = isEnabled
    }

    public func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled {
            responses.removeAll()
        }
    }

    public func record(_ response: CapturedInboxResponse) {
        guard isEnabled else {
            return
        }
        responses.append(response)
        if responses.count > capacity {
            responses.removeFirst(responses.count - capacity)
        }
    }
}

/// Fetches the inbox again for a debug export and returns the responses
/// as received, one per page.
public protocol InboxRawFetching: Sendable {
    func fetchRawInbox() async throws -> [CapturedInboxResponse]
}
