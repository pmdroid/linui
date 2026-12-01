import Foundation
import LinUICore

/// Builds debug exports for inbox rows, so a row with missing data shows
/// where it went missing: Linear's raw node, the decoded model, the cached
/// record and what the row shows, with nil and fallback fields flagged.
///
/// Bundle layout (inside `rootName/`):
/// - `bundle.json`: app, build SHA, macOS version, options, capture state,
///   optional workspace id, and an index of the files below
/// - `items/NNN-<id>.json`: one row (see `InboxDebugItemDocument`)
/// - `responses/NN-meta.json`, `responses/NN-body.json`: each inbox
///   response, the body exactly as received unless redaction changed it
/// - `queries/<name>.graphql`: the documents the app sends
/// - `logs.txt`: recent log lines of LinUI's subsystem
///
/// Everything passes through `DebugRedactor` first.
public enum InboxDebugExporter {
    public static let formatVersion = 1

    public static func bundle(_ input: InboxDebugInput) throws -> InboxDebugBundle {
        let pages = input.responses.enumerated().map { ParsedPage(index: $0 + 1, response: $1) }
        let redactor = makeRedactor(input, pages: pages)
        let cached = cachedByID(input.cachedItems)

        var files: [StoredZip.Entry] = []
        var documents: [DebugJSON] = []
        var index: [DebugJSON] = []
        for (position, item) in input.items.enumerated() {
            let raw = pages.reversed().lazy.compactMap { $0.lookup(item.id) }.first
            let document = try redactor.redact(InboxDebugItemDocument.make(
                item: item,
                raw: raw,
                cached: cached?[item.id],
                cacheAvailable: input.cachedItems != nil,
                rawNote: input.rawNote
            ))
            let path = "items/\(padded(position + 1, width: 3))-\(safeName(item.id)).json"
            try files.append(StoredZip.Entry(path: path, data: document.encoded()))
            documents.append(document)
            index.append(.object([
                "id": .string(item.id),
                "file": .string(path),
                "typename": raw.flatMap { $0.node["__typename"] } ?? .null,
                "missingData": document["report"]?["missingData"] ?? .null,
                "rawSource": document["raw"]?["source"] ?? .null,
            ]))
        }
        for page in pages {
            files += try page.files(redactor: redactor)
        }
        for query in input.queryDocuments {
            files.append(StoredZip.Entry(
                path: "queries/\(safeName(query.name)).graphql",
                data: Data(query.document.utf8)
            ))
        }
        let logs = input.logLines.map(redactor.redact(text:)).joined(separator: "\n")
        files.append(StoredZip.Entry(path: "logs.txt", data: Data(logs.utf8)))
        let manifest = redactor.redact(manifest(input, pages: pages, items: index))
        try files.insert(StoredZip.Entry(path: "bundle.json", data: manifest.encoded()), at: 0)
        return InboxDebugBundle(
            rootName: rootName(for: input.generatedAt),
            files: files,
            items: documents,
            generatedAt: input.generatedAt
        )
    }

    /// One row as pretty JSON, for Copy Debug Data: the row's document with
    /// the app, system and query it came from. Raw responses and logs stay
    /// in the bundle.
    public static func clipboardText(_ input: InboxDebugInput) throws -> String {
        let bundle = try bundle(input)
        var fields = environment(input)
        fields["format"] = .string("linui-debug-item")
        fields["items"] = .array(bundle.items)
        let redacted = DebugRedactor(hashPersonalData: input.options.hashPersonalData)
            .redact(.object(fields))
        // JSONEncoder writes UTF-8.
        return try String(bytes: redacted.encoded(), encoding: .utf8) ?? ""
    }

    /// Ids of every row in the responses' raw nodes. The app re-fetches
    /// when a row to export isn't among them.
    public static func nodeIDs(in responses: [CapturedInboxResponse]) -> Set<String> {
        var ids: Set<String> = []
        for (index, response) in responses.enumerated() {
            ids.formUnion(ParsedPage(index: index + 1, response: response).nodes.keys)
        }
        return ids
    }

    // MARK: - Pieces

    private static func makeRedactor(_ input: InboxDebugInput, pages: [ParsedPage]) -> DebugRedactor {
        var names: Set<String> = []
        for page in pages {
            if let json = page.json {
                names.formUnion(DebugRedactor.personalNames(in: json))
            }
        }
        for item in input.items + (input.cachedItems ?? []) {
            if let json = try? DebugJSON(encoding: item) {
                names.formUnion(DebugRedactor.personalNames(in: json))
            }
        }
        return DebugRedactor(hashPersonalData: input.options.hashPersonalData, names: names)
    }

    private static func cachedByID(_ items: [InboxItem]?) -> [String: InboxItem]? {
        items.map { Dictionary($0.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    }

    private static func environment(_ input: InboxDebugInput) -> [String: DebugJSON] {
        var fields: [String: DebugJSON] = [
            "generatedAt": .string(ISO8601DateFormatter().string(from: input.generatedAt)),
            "app": (try? DebugJSON(encoding: input.app)) ?? .null,
            "options": (try? DebugJSON(encoding: input.options)) ?? .null,
            "queries": .array(input.queryDocuments.map { .string($0.name) }),
        ]
        if input.options.includeWorkspaceID, let workspaceID = input.workspaceID {
            fields["workspaceID"] = .string(workspaceID)
        }
        return fields
    }

    private static func manifest(
        _ input: InboxDebugInput,
        pages: [ParsedPage],
        items: [DebugJSON]
    ) -> DebugJSON {
        var fields = environment(input)
        fields["format"] = .string("linui-debug-bundle")
        fields["formatVersion"] = .int(formatVersion)
        fields["capture"] = .object([
            "enabled": .bool(input.captureEnabled),
            "capturedResponses": .int(input.responses.count(where: { $0.source == .capture })),
            "refetchedResponses": .int(input.responses.count(where: { $0.source == .refetch })),
            "note": input.rawNote.map(DebugJSON.string) ?? .null,
        ])
        fields["cache"] = .object([
            "available": .bool(input.cachedItems != nil),
            "formatVersion": .int(WorkspaceCacheFormat.version),
            "rows": input.cachedItems.map { .int($0.count) } ?? .null,
        ])
        fields["queries"] = .array(input.queryDocuments.map { query in
            .object([
                "name": .string(query.name),
                "file": .string("queries/\(safeName(query.name)).graphql"),
                "usage": .string(query.usage),
            ])
        })
        fields["responses"] = .array(pages.map { page in
            .object(["meta": .string(page.metaPath), "body": .string(page.bodyPath)])
        })
        fields["items"] = .array(items)
        fields["summary"] = .object([
            "items": .int(items.count),
            "missingData": .int(items.count(where: { $0["missingData"] == .bool(true) })),
            "withoutRaw": .int(items.count(where: { $0["rawSource"] == .string("unavailable") })),
        ])
        fields["logs"] = .object(["file": .string("logs.txt"), "lines": .int(input.logLines.count)])
        return .object(fields)
    }

    private static func rootName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "linui-debug-\(formatter.string(from: date))"
    }

    static func padded(_ number: Int, width: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    static func safeName(_ text: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return String(text.map { allowed.contains($0) ? $0 : "_" }.prefix(64))
    }
}

/// One captured response, parsed once.
struct ParsedPage {
    let index: Int
    let response: CapturedInboxResponse
    /// The body as JSON; nil when it isn't JSON.
    let json: DebugJSON?
    /// Raw nodes by id, as Linear sent them.
    let nodes: [String: DebugJSON]
    /// The rows LinUI's decoder makes from the body.
    let decoded: [String: InboxItem]
    let decodeError: String?

    init(index: Int, response: CapturedInboxResponse) {
        self.index = index
        self.response = response
        json = try? DebugJSON(data: response.body)
        var nodes: [String: DebugJSON] = [:]
        for node in json?["data"]?["inboxNotifications"]?["nodes"]?.arrayValue ?? [] {
            if let id = node["id"]?.stringValue, nodes[id] == nil {
                nodes[id] = node
            }
        }
        self.nodes = nodes
        do {
            let page = try InboxNotificationsDecoder.decode(response.body)
            decoded = Dictionary(page.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            decodeError = nil
        } catch {
            decoded = [:]
            decodeError = (error as? LinearDecodingError)?.message ?? String(describing: error)
        }
    }

    var metaPath: String {
        "responses/\(InboxDebugExporter.padded(index, width: 2))-meta.json"
    }

    var bodyPath: String {
        "responses/\(InboxDebugExporter.padded(index, width: 2))-body.json"
    }

    func lookup(_ id: String) -> RawNode? {
        nodes[id].map { RawNode(page: self, node: $0, decoded: decoded[id]) }
    }

    /// The body exactly as received when redaction leaves it alone;
    /// otherwise the redacted JSON (or text).
    func files(redactor: DebugRedactor) throws -> [StoredZip.Entry] {
        let body: Data
        let redactedBody: Bool
        if let json {
            let redacted = redactor.redact(json)
            redactedBody = redacted != json
            body = redactedBody ? try redacted.encoded() : response.body
        } else {
            // Latin-1 maps every byte, so a body that isn't UTF-8 is still scrubbed.
            let text = String(bytes: response.body, encoding: .utf8)
                ?? String(bytes: response.body, encoding: .isoLatin1) ?? ""
            let redacted = redactor.redact(text: text)
            redactedBody = redacted != text
            body = redactedBody ? Data(redacted.utf8) : response.body
        }
        let meta = DebugJSON.object([
            "source": .string(response.source.rawValue),
            "capturedAt": .string(ISO8601DateFormatter().string(from: response.capturedAt)),
            "operation": .string(response.operation),
            "variables": .object(["after": response.cursor.map(DebugJSON.string) ?? .null]),
            "statusCode": .int(response.statusCode),
            "requestHeaders": .object(redactor.redact(headers: response.requestHeaders)
                .mapValues(DebugJSON.string)),
            "responseHeaders": .object(redactor.redact(headers: response.responseHeaders)
                .mapValues(DebugJSON.string)),
            "body": .string(bodyPath),
            "bodyIsExact": .bool(!redactedBody),
            "nodes": .int(nodes.count),
            "decodeError": decodeError.map(DebugJSON.string) ?? .null,
        ])
        return try [
            StoredZip.Entry(path: metaPath, data: meta.encoded()),
            StoredZip.Entry(path: bodyPath, data: body),
        ]
    }
}

/// A row's node in one response.
struct RawNode {
    let page: ParsedPage
    let node: DebugJSON
    let decoded: InboxItem?
}
