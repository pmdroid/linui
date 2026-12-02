import Foundation
import LinUICore

/// Where an `AgentRunLog` keeps finished runs between launches, per Linear
/// user.
public protocol AgentRunStore: Sendable {
    func load(userID: String) -> [AgentRun]
    func save(_ runs: [AgentRun], userID: String)
}

/// One JSON file per user in `directory`. The app uses
/// `Application Support/<bundle id>/Account/AgentSessions`, which sign-out
/// deletes with the rest of the account's data (`LocalAccountData`).
public struct FileAgentRunStore: AgentRunStore {
    public static let version = 1

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/<bundle id>/Account/AgentSessions`, or nil
    /// without an Application Support folder.
    public static func standard(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        fileManager: FileManager = .default
    ) -> FileAgentRunStore? {
        guard let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else {
            return nil
        }
        let account = LocalAccountData.accountDirectory(
            in: support,
            bundleIdentifier: bundleIdentifier ?? LocalAccountData.fallbackBundleIdentifier
        )
        return FileAgentRunStore(directory: account.appendingPathComponent(
            "AgentSessions",
            isDirectory: true
        ))
    }

    public func url(userID: String) -> URL {
        let safe = String(userID.unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" ? Character(scalar) : "_"
        })
        return directory.appendingPathComponent("\(safe).json", isDirectory: false)
    }

    public func load(userID: String) -> [AgentRun] {
        guard let data = try? Data(contentsOf: url(userID: userID)),
              let file = try? Self.decoder.decode(File.self, from: data),
              file.version == Self.version, file.userID == userID
        else {
            return []
        }
        return file.runs.filter { $0.job.kind != .legacy }
    }

    public func save(_ runs: [AgentRun], userID: String) {
        guard let data = try? Self.encoder.encode(File(version: Self.version, userID: userID, runs: runs))
        else {
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(userID: userID), options: .atomic)
    }

    private struct File: Codable {
        var version: Int
        var userID: String
        var runs: [AgentRun]
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Keeps runs in memory, for tests and previews.
public final class InMemoryAgentRunStore: AgentRunStore, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: [AgentRun]] = [:]

    public init(_ files: [String: [AgentRun]] = [:]) {
        self.files = files
    }

    public func load(userID: String) -> [AgentRun] {
        lock.withLock { files[userID] ?? [] }
    }

    public func save(_ runs: [AgentRun], userID: String) {
        lock.withLock { files[userID] = runs }
    }
}
