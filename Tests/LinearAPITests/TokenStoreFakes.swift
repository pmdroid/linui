import Foundation
@testable import LinearAPI
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A value guarded by a lock, for fakes read from several tasks.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }

    var current: Value {
        withValue { $0 }
    }
}

final class FakeClock: Sendable {
    private let date: Locked<Date>

    init(_ date: Date) {
        self.date = Locked(date)
    }

    var now: Date {
        date.current
    }

    func set(_ newDate: Date) {
        date.withValue { $0 = newDate }
    }
}

final class InMemoryTokenPersistence: TokenPersistence {
    let stored: Locked<OAuthTokens?>
    let saves = Locked(0)
    /// While true, saves fail like a denied Keychain write.
    let failSaves = Locked(false)
    /// Shared with the fake HTTP transport to check the order of operations.
    let journal: Locked<[String]>

    init(_ tokens: OAuthTokens? = nil, journal: Locked<[String]> = Locked([])) {
        stored = Locked(tokens)
        self.journal = journal
    }

    func load() throws -> OAuthTokens? {
        stored.current
    }

    func save(_ tokens: OAuthTokens) throws {
        if failSaves.current {
            journal.withValue { $0.append("keychain.save-failed") }
            throw KeychainError.status(KeychainError.authFailed)
        }
        stored.withValue { $0 = tokens }
        saves.withValue { $0 += 1 }
        journal.withValue { $0.append("keychain.save") }
    }

    func delete() throws {
        stored.withValue { $0 = nil }
        journal.withValue { $0.append("keychain.delete") }
    }
}

/// Opens once, then lets every waiter through.
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen {
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

final class FakeHTTP: HTTPTransport {
    typealias Handler = @Sendable (URLRequest) async throws -> (Int, String)

    let requests = Locked<[URLRequest]>([])
    let journal: Locked<[String]>
    private let handler: Handler

    init(journal: Locked<[String]> = Locked([]), handler: @escaping Handler) {
        self.journal = journal
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.withValue { $0.append(request) }
        journal.withValue { $0.append(request.url?.path ?? "") }
        let (status, body) = try await handler(request)
        let response = try #require(HTTPURLResponse(
            url: request.url ?? LinearEndpoint.graphql,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        ))
        return (Data(body.utf8), response)
    }

    func requests(to url: URL) -> [URLRequest] {
        requests.current.filter { $0.url == url }
    }
}

extension URLRequest {
    var formFields: [String: String] {
        let body = httpBody.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            let key = parts[0].removingPercentEncoding ?? parts[0]
            let value = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : ""
            fields[key] = value
        }
        return fields
    }

    var bearerToken: String? {
        value(forHTTPHeaderField: "Authorization").map { $0.replacingOccurrences(of: "Bearer ", with: "") }
    }
}

func tokenResponse(access: String, refresh: String, expiresIn: Int = 86400) -> String {
    """
    {"access_token":"\(access)","token_type":"Bearer","expires_in":\(expiresIn),\
    "scope":"read write","refresh_token":"\(refresh)"}
    """
}

/// Polls until `condition` holds, yielding between checks.
func eventually(_ condition: @Sendable () -> Bool) async throws {
    for _ in 0 ..< 2000 {
        if condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("Condition never became true")
}
