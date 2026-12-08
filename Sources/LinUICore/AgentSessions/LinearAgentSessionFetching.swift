import Foundation

/// Reads Linear agent sessions. The app uses LinearAPI's
/// `LinearAgentSessionClient`; the sample workspace and tests use fakes.
public protocol LinearAgentSessionFetching: Sendable {
    /// The workspace's most recently updated sessions, at most `limit`.
    func fetchSessions(limit: Int) async throws -> [LinearAgentSession]
    func fetchOverviewSessions(includeHistory: Bool) async throws -> [LinearAgentSession]
    func fetchSessionHistory() async throws -> [LinearAgentSession]
    /// One session with its newest activities.
    func fetchSession(id: String) async throws -> LinearAgentSessionDetail
}

public extension LinearAgentSessionFetching {
    func fetchOverviewSessions(includeHistory: Bool) async throws -> [LinearAgentSession] {
        if includeHistory {
            return try await fetchSessionHistory()
        }
        return try await fetchSessions(limit: 50)
    }

    func fetchSessionHistory() async throws -> [LinearAgentSession] {
        try await fetchSessions(limit: 200)
    }
}

/// Keeps the last session list so the panel isn't empty while the first
/// refresh after launch is on its way.
public protocol LinearAgentSessionCaching: Sendable {
    func load() async -> [LinearAgentSession]?
    func save(_ sessions: [LinearAgentSession]) async
}

/// One JSON file holding a workspace's session list. Activities are not
/// saved: they can quote code and diffs, and the panel fetches them again.
///
/// The app keeps it in `Caches/<bundle id>/AgentSessions`, which sign-out
/// deletes with the rest of the account's data (`LocalAccountData`).
public actor FileLinearAgentSessionCache: LinearAgentSessionCaching {
    public nonisolated let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `Caches/<bundle id>/AgentSessions/<workspace>.json`, or nil without a
    /// Caches folder.
    public static func standard(
        workspaceID: String,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        fileManager: FileManager = .default
    ) -> FileLinearAgentSessionCache? {
        guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let bundleID = bundleIdentifier ?? LocalAccountData.fallbackBundleIdentifier
        let safeName = workspaceID.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return FileLinearAgentSessionCache(url: caches
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("AgentSessions", isDirectory: true)
            .appendingPathComponent("\(safeName.isEmpty ? "workspace" : safeName).json", isDirectory: false))
    }

    public func load() -> [LinearAgentSession]? {
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? Self.decoder.decode(CachedSessions.self, from: data).sessions
    }

    public func save(_ sessions: [LinearAgentSession]) {
        let cached = sessions.map { session in
            var snapshot = session
            snapshot.latestActivity = nil
            return snapshot
        }
        guard let data = try? Self.encoder.encode(CachedSessions(sessions: cached)) else {
            return
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }

    private struct CachedSessions: Codable {
        static let currentVersion = 1
        var version = currentVersion
        var sessions: [LinearAgentSession]
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

/// Keeps the list in memory only: tests and the sample workspace.
public actor InMemoryLinearAgentSessionCache: LinearAgentSessionCaching {
    private var sessions: [LinearAgentSession]?

    public init(sessions: [LinearAgentSession]? = nil) {
        self.sessions = sessions
    }

    public func load() -> [LinearAgentSession]? {
        sessions
    }

    public func save(_ sessions: [LinearAgentSession]) {
        self.sessions = sessions
    }
}

/// How often the panel asks Linear again. Linear offers GraphQL
/// subscriptions for agent sessions, but LinUI hasn't confirmed they reach
/// a user OAuth token (docs/realtime-subscriptions.md), and session webhooks
/// go only to the agent's app, so this polls: fast while the panel is open
/// and a session runs, slowly when nothing is on screen.
public enum LinearAgentSessionPolling {
    public static func interval(overviewVisible: Bool, anyRunning: Bool) -> Duration {
        switch (overviewVisible, anyRunning) {
        case (true, true): .seconds(5)
        case (true, false): .seconds(20)
        case (false, true): .seconds(60)
        case (false, false): .seconds(300)
        }
    }
}
