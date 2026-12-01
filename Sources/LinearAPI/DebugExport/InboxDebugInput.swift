import Foundation
import LinUICore

/// The build and system a debug export came from.
public struct DebugAppInfo: Equatable, Sendable, Codable {
    public var appVersion: String
    public var build: String
    /// The git commit `Scripts/build.sh` wrote into Info.plist, or `unknown`.
    public var buildSHA: String
    public var osVersion: String

    public init(appVersion: String, build: String, buildSHA: String, osVersion: String) {
        self.appVersion = appVersion
        self.build = build
        self.buildSHA = buildSHA
        self.osVersion = osVersion
    }
}

/// A GraphQL document LinUI sends, as it sends it.
public struct DebugQueryDocument: Equatable, Sendable {
    public var name: String
    public var document: String
    /// When the app sends it.
    public var usage: String

    public init(name: String, document: String, usage: String) {
        self.name = name
        self.document = document
        self.usage = usage
    }

    /// `LinearInboxClient.inboxQuery`: every poll, and the export's re-fetch.
    public static let inbox = DebugQueryDocument(
        name: LinearInboxClient.inboxOperationName,
        document: LinearInboxClient.inboxQuery,
        usage: "Every inbox poll, and the debug export's re-fetch (LinearInboxClient.inboxQuery)."
    )
}

public struct DebugExportOptions: Equatable, Sendable, Codable {
    /// Replace names and email addresses with short hashes. On by default.
    public var hashPersonalData: Bool
    /// Name the workspace by id. Off by default.
    public var includeWorkspaceID: Bool

    public init(hashPersonalData: Bool = true, includeWorkspaceID: Bool = false) {
        self.hashPersonalData = hashPersonalData
        self.includeWorkspaceID = includeWorkspaceID
    }
}

/// Everything a debug export is built from. The app gathers it
/// (`AppInbox.debugExportInput`); `InboxDebugExporter` turns it into files.
public struct InboxDebugInput: Sendable {
    /// The rows to export, as the app shows them now.
    public var items: [InboxItem]
    /// The offline cache's rows. Nil when there is no cache to read
    /// (the sample workspace, or a cache that failed to load).
    public var cachedItems: [InboxItem]?
    /// Inbox responses, oldest first: the capture buffer, then any re-fetch.
    public var responses: [CapturedInboxResponse]
    /// Why raw responses are missing or incomplete, such as a failed re-fetch.
    public var rawNote: String?
    /// Whether Settings › Developer capture was on.
    public var captureEnabled: Bool
    public var queryDocuments: [DebugQueryDocument]
    /// Recent log lines of LinUI's subsystem, oldest first.
    public var logLines: [String]
    public var app: DebugAppInfo
    /// Written only with `options.includeWorkspaceID`.
    public var workspaceID: String?
    public var generatedAt: Date
    public var options: DebugExportOptions

    public init(
        items: [InboxItem],
        cachedItems: [InboxItem]? = nil,
        responses: [CapturedInboxResponse] = [],
        rawNote: String? = nil,
        captureEnabled: Bool = false,
        queryDocuments: [DebugQueryDocument] = [.inbox],
        logLines: [String] = [],
        app: DebugAppInfo,
        workspaceID: String? = nil,
        generatedAt: Date = Date(),
        options: DebugExportOptions = DebugExportOptions()
    ) {
        self.items = items
        self.cachedItems = cachedItems
        self.responses = responses
        self.rawNote = rawNote
        self.captureEnabled = captureEnabled
        self.queryDocuments = queryDocuments
        self.logLines = logLines
        self.app = app
        self.workspaceID = workspaceID
        self.generatedAt = generatedAt
        self.options = options
    }
}

/// A finished export: files under one folder, and the zip of them.
public struct InboxDebugBundle: Sendable {
    /// The folder every file sits in, such as `linui-debug-20261201-221500`.
    public var rootName: String
    /// Paths relative to `rootName`.
    public var files: [StoredZip.Entry]
    /// One redacted document per exported row, in export order.
    public var items: [DebugJSON]
    public var generatedAt: Date

    public func file(_ path: String) -> Data? {
        files.first { $0.path == path }?.data
    }

    /// The bundle as a zip with every file inside `rootName/`.
    public func zipData() -> Data {
        let entries = files.map { StoredZip.Entry(path: "\(rootName)/\($0.path)", data: $0.data) }
        return StoredZip.archive(entries, modified: generatedAt)
    }

    public var suggestedFilename: String {
        "\(rootName).zip"
    }
}
