import Foundation
@testable import GitHubAPI
import LinearAPI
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

    func advance(by seconds: TimeInterval) {
        date.withValue { $0 = $0.addingTimeInterval(seconds) }
    }
}

final class InMemoryCredentialPersistence: GitHubCredentialPersistence {
    let stored: Locked<GitHubCredential?>
    let saves = Locked(0)
    let deletes = Locked(0)
    /// While true, saves fail like a denied Keychain write.
    let failSaves: Locked<Bool>

    init(_ credential: GitHubCredential? = nil, failSaves: Bool = false) {
        stored = Locked(credential)
        self.failSaves = Locked(failSaves)
    }

    func load() throws -> GitHubCredential? {
        stored.current
    }

    func save(_ credential: GitHubCredential) throws {
        if failSaves.current {
            throw KeychainError.status(KeychainError.authFailed)
        }
        stored.withValue { $0 = credential }
        saves.withValue { $0 += 1 }
    }

    func delete() throws {
        stored.withValue { $0 = nil }
        deletes.withValue { $0 += 1 }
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
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.withValue { $0.append(request) }
        let (status, body) = try await handler(request)
        let response = try #require(HTTPURLResponse(
            url: request.url ?? GitHubAuthEndpoint.user,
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

enum GitHubWire {
    static let deviceCode = """
    {"device_code":"device-1","user_code":"WDJB-MJHT","verification_uri":"https://github.com/login/device",\
    "expires_in":900,"interval":5}
    """

    static func tokens(access: String, refresh: String? = nil) -> String {
        guard let refresh else {
            return #"{"access_token":"\#(access)","token_type":"bearer","scope":""}"#
        }
        return """
        {"access_token":"\(access)","expires_in":28800,"refresh_token":"\(refresh)",\
        "refresh_token_expires_in":15897600,"token_type":"bearer","scope":""}
        """
    }

    static func error(_ code: String) -> String {
        #"{"error":"\#(code)","error_description":"\#(code)"}"#
    }

    static let user = """
    {"login":"octo-reviewer","id":4242,"name":"Octo Reviewer",\
    "avatar_url":"https://avatars.githubusercontent.com/u/4242?v=4"}
    """
}

let reviewer = GitHubAccount(
    id: 4242,
    login: "octo-reviewer",
    name: "Octo Reviewer",
    avatarURL: URL(string: "https://avatars.githubusercontent.com/u/4242?v=4")
)

/// Polls until `condition` holds, yielding between checks.
func eventually(_ condition: @Sendable () async -> Bool) async throws {
    for _ in 0 ..< 2000 {
        if await condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("Condition never became true")
}
