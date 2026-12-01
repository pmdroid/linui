import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Secrets the fixture and headers carry. None may reach an export.
private let secrets = [
    "lin_oauth_8f2d0c9e1b7a4f6e",
    "ghp_AbCdEfGhIjKlMnOpQrStUvWxYz0123456789",
    "lin_oauth_headertoken123",
    "Bearer lin_oauth_headertoken123",
    "session=abc123cookie",
    "gho_LogLineToken1234567890abcd",
]

/// Every byte as a character: a zip holds binary headers, and the secrets
/// searched for are ASCII.
private func text(_ data: Data) -> String {
    String(bytes: data, encoding: .isoLatin1) ?? ""
}

struct InboxDebugExportTests {
    private let generatedAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let app = DebugAppInfo(
        appVersion: "0.1.0",
        build: "1",
        buildSHA: "abc1234",
        osVersion: "macOS 15.1"
    )

    // MARK: - Shape

    @Test func singleItemExportHasEveryLayer() throws {
        let input = try makeInput(ids: ["complete-issue"])
        let bundle = try InboxDebugExporter.bundle(input)

        let paths = bundle.files.map(\.path)
        #expect(paths == [
            "bundle.json",
            "items/001-complete-issue.json",
            "responses/01-meta.json",
            "responses/01-body.json",
            "queries/LinUIInbox.graphql",
            "logs.txt",
        ])
        let item = try #require(bundle.items.first)
        #expect(item["id"] == .string("complete-issue"))
        #expect(item["type"] == .string("issueNewComment"))
        #expect(item["typename"] == .string("IssueNotification"))
        #expect(item["raw"]?["source"] == .string("capture"))
        #expect(item["raw"]?["node"]?["issue"]?["identifier"] == .string("ENG-7"))
        #expect(item["decoded"]?["issueIdentifier"] == .string("ENG-7"))
        #expect(item["cached"]?["status"] == .string("cached"))
        #expect(item["cached"]?["formatVersion"] == .int(WorkspaceCacheFormat.version))
        #expect(item["cached"]?["payload"]?["id"] == .string("complete-issue"))
        #expect(item["shown"]?["id"] == .string("complete-issue"))
        #expect(item["display"]?["title"] == .string("Inbox rows lose their actor"))
        #expect(item["display"]?["eventLabel"] == .string("commented"))
        #expect(item["display"]?["category"] == .string("issue"))
        #expect(item["display"]?["url"] == .string("https://linear.app/acme/issue/ENG-7#comment-1"))
        #expect(item["matches"]?["decodedEqualsShown"] == .bool(true))
        #expect(item["matches"]?["cachedEqualsDecoded"] == .bool(true))
        #expect(item["report"]?["missingData"] == .bool(false))

        let manifest = try DebugJSON(data: #require(bundle.file("bundle.json")))
        #expect(manifest["format"] == .string("linui-debug-bundle"))
        #expect(manifest["app"]?["buildSHA"] == .string("abc1234"))
        #expect(manifest["app"]?["osVersion"] == .string("macOS 15.1"))
        #expect(manifest["capture"]?["enabled"] == .bool(true))
        #expect(manifest["workspaceID"] == nil)
        let query = try #require(bundle.file("queries/LinUIInbox.graphql"))
        #expect(String(bytes: query, encoding: .utf8) == LinearInboxClient.inboxQuery)
    }

    @Test func multiItemExportKeepsSelectionOrder() throws {
        let ids = ["doc-only-id", "pr-only-id", "complete-issue"]
        let bundle = try InboxDebugExporter.bundle(makeInput(ids: ids))

        #expect(bundle.items.map { $0["id"]?.stringValue } == ids)
        let itemFiles = bundle.files.map(\.path).filter { $0.hasPrefix("items/") }
        #expect(itemFiles == [
            "items/001-doc-only-id.json",
            "items/002-pr-only-id.json",
            "items/003-complete-issue.json",
        ])
        let manifest = try DebugJSON(data: #require(bundle.file("bundle.json")))
        #expect(manifest["summary"]?["items"] == .int(3))
        #expect(manifest["summary"]?["missingData"] == .int(2))
        #expect(manifest["items"]?.arrayValue?.map { $0["file"]?.stringValue } == itemFiles)

        let archive = bundle.zipData()
        let entries = try #require(StoredZip.entries(in: archive))
        #expect(entries.map(\.path) == bundle.files.map { "\(bundle.rootName)/\($0.path)" })
        #expect(entries.map(\.data) == bundle.files.map(\.data))
        #expect(bundle.suggestedFilename == "linui-debug-20270115-080000.zip")
    }

    @Test func clipboardTextIsOneRowAsJSON() throws {
        let text = try InboxDebugExporter.clipboardText(makeInput(ids: ["pr-only-id"]))
        let json = try DebugJSON(data: Data(text.utf8))
        #expect(json["format"] == .string("linui-debug-item"))
        #expect(json["items"]?.arrayValue?.count == 1)
        #expect(json["items"]?.arrayValue?.first?["typename"] == .string("PullRequestNotification"))
        for secret in secrets {
            #expect(!text.contains(secret))
        }
    }

    // MARK: - Missing data report

    @Test func pullRequestWithOnlyAnIDIsFlagged() throws {
        let item = try exportedItem("pr-only-id")
        let report = try #require(item["report"])
        #expect(report["missingData"] == .bool(true))
        let title = try finding("title", in: report)
        #expect(title["problem"] == .string("fallback"))
        #expect(title["shown"] == .string("Pull request"))
        #expect(title["expected"] == .bool(true))
        #expect(try finding("snippet", in: report)["expected"] == .bool(true))
        #expect(gaps(in: report).contains { $0.contains("pullRequestCommentId") })
        #expect(item["raw"]?["node"]?["pullRequestId"] == .string("f3c1a6a0-0000-4000-8000-0000000000aa"))
        #expect(item["display"]?["title"] == .string("Pull request"))
    }

    @Test func documentWithOnlyAnIDIsFlagged() throws {
        let item = try exportedItem("doc-only-id")
        let report = try #require(item["report"])
        #expect(report["missingData"] == .bool(true))
        let title = try finding("title", in: report)
        #expect(title["problem"] == .string("fallback"))
        #expect(title["shown"] == .string("Document"))
        #expect(try finding("message.comment", in: report)["expected"] == .bool(true))
        #expect(gaps(in: report).contains { $0.contains("documentId") })
        #expect(item["typename"] == .string("DocumentNotification"))
    }

    @Test func externalUserActorFallsBackToLinearAndIsReported() throws {
        let item = try exportedItem("external-reviewer")
        let report = try #require(item["report"])
        #expect(report["missingData"] == .bool(true))
        let actor = try finding("actor", in: report)
        #expect(actor["problem"] == .string("fallback"))
        #expect(actor["shown"] == .string("Linear"))
        #expect(item["display"]?["actor"]?["isPlaceholder"] == .bool(true))
        #expect(item["display"]?["summary"] == .string("Linear requested your review"))
        // Linear sent it; the decoder dropped it.
        #expect(report["rawKeysNotDecoded"] == .array([.string("externalUserActor")]))
        #expect(try finding("externalUserActor", in: report)["problem"] == .string("dropped"))
        #expect(gaps(in: report).contains { $0.contains("not externalUserActor") })
        #expect(item["raw"]?["node"]?["externalUserActor"]?["id"] == .string("ext-1"))
    }

    @Test func rowWithoutRawResponseSaysWhy() throws {
        var input = try makeInput(ids: ["pr-only-id"])
        input.responses = []
        input.rawNote = "Re-fetch failed: offline"
        let item = try #require(InboxDebugExporter.bundle(input).items.first)
        #expect(item["raw"]?["source"] == .string("unavailable"))
        #expect(item["raw"]?["reason"] == .string("Re-fetch failed: offline"))
        #expect(item["decoded"] == .null)
        #expect(item["typename"] == .null)
    }

    @Test func nodeIDsListEveryRowInTheResponses() throws {
        let input = try makeInput(ids: [])
        #expect(InboxDebugExporter.nodeIDs(in: input.responses)
            == ["pr-only-id", "doc-only-id", "external-reviewer", "complete-issue"])
        #expect(InboxDebugExporter.nodeIDs(in: []).isEmpty)
    }

    @Test func newestResponseWins() throws {
        var input = try makeInput(ids: ["pr-only-id"])
        var refetched = try #require(input.responses.first)
        refetched.source = .refetch
        input.responses.append(refetched)
        let item = try #require(InboxDebugExporter.bundle(input).items.first)
        #expect(item["raw"]?["source"] == .string("refetch"))
        #expect(item["raw"]?["response"] == .string("responses/02-body.json"))
    }

    // MARK: - Redaction

    @Test func defaultExportHasNoTokensAuthorizationOrCookies() throws {
        let bundle = try InboxDebugExporter.bundle(makeInput(ids: ["complete-issue", "external-reviewer"]))
        let archive = text(bundle.zipData())
        for secret in secrets {
            #expect(!archive.contains(secret), "\(secret) leaked into the export")
        }
        for file in bundle.files {
            let content = text(file.data)
            for secret in secrets {
                #expect(!content.contains(secret), "\(secret) leaked into \(file.path)")
            }
        }
        let meta = try DebugJSON(data: #require(bundle.file("responses/01-meta.json")))
        #expect(meta["requestHeaders"]?["Authorization"] == .string(DebugRedactor.redacted))
        #expect(meta["responseHeaders"]?["Set-Cookie"] == .string(DebugRedactor.redacted))
        #expect(meta["responseHeaders"]?["X-RateLimit-Requests-Remaining"] == .string("4999"))
        #expect(meta["bodyIsExact"] == .bool(false))
    }

    @Test func namesAndEmailsAreHashedByDefault() throws {
        let bundle = try InboxDebugExporter.bundle(makeInput(ids: ["complete-issue", "external-reviewer"]))
        let archive = text(bundle.zipData())
        for personal in ["Maya Chen", "Octo Reviewer", "octo.reviewer@example.com", "maya.chen@example.com"] {
            #expect(!archive.contains(personal), "\(personal) wasn't hashed")
        }
        let item = try #require(bundle.items.first)
        let hashed = DebugRedactor.hash("Maya Chen", kind: "person")
        #expect(item["display"]?["actor"]?["displayName"] == .string(hashed))
        #expect(item["display"]?["summary"] == .string("\(hashed) commented"))
        // Projects, teams and the placeholder actor are not people.
        #expect(archive.contains("Engineering"))
        #expect(bundle.items.last?["display"]?["actor"]?["displayName"] == .string("Linear"))
    }

    @Test func hashingCanBeTurnedOffButSecretsStayRedacted() throws {
        var input = try makeInput(ids: ["complete-issue", "external-reviewer"])
        input.options = DebugExportOptions(hashPersonalData: false, includeWorkspaceID: true)
        input.workspaceID = "workspace-1"
        let bundle = try InboxDebugExporter.bundle(input)
        let archive = text(bundle.zipData())
        #expect(archive.contains("Maya Chen"))
        #expect(archive.contains("octo.reviewer@example.com"))
        for secret in secrets {
            #expect(!archive.contains(secret), "\(secret) leaked into the export")
        }
        let manifest = try DebugJSON(data: #require(bundle.file("bundle.json")))
        #expect(manifest["workspaceID"] == .string("workspace-1"))
    }

    @Test func untouchedBodyIsKeptByteForByte() throws {
        var input = try makeInput(ids: ["pr-only-id"])
        input.options.hashPersonalData = false
        let body = try fixture("inbox-debug-export.json")
        let clean = try #require(String(bytes: body, encoding: .utf8))
            .replacingOccurrences(of: "lin_oauth_8f2d0c9e1b7a4f6e", with: "a token")
            .replacingOccurrences(of: "ghp_AbCdEfGhIjKlMnOpQrStUvWxYz0123456789", with: "another")
        input.responses[0].body = Data(clean.utf8)
        let bundle = try InboxDebugExporter.bundle(input)
        #expect(bundle.file("responses/01-body.json") == Data(clean.utf8))
    }

    @Test func redactorScrubsHeaderLinesAndTokensInText() {
        let redactor = DebugRedactor(hashPersonalData: false)
        let text = """
        Authorization: Bearer lin_oauth_abcdef123
        cookie: session=1
        refresh_token=lin_refresh_zzz&client_id=x
        {"access_token": "plain-secret"}
        """
        let redacted = redactor.redact(text: text)
        #expect(!redacted.contains("lin_oauth_abcdef123"))
        #expect(!redacted.contains("session=1"))
        #expect(!redacted.contains("lin_refresh_zzz"))
        #expect(!redacted.contains("plain-secret"))
        #expect(redacted.contains("client_id=x"))
    }

    // MARK: - Helpers

    private func exportedItem(_ id: String) throws -> DebugJSON {
        try #require(InboxDebugExporter.bundle(makeInput(ids: [id])).items.first)
    }

    private func finding(_ field: String, in report: DebugJSON) throws -> DebugJSON {
        try #require(report["findings"]?.arrayValue?.first { $0["field"] == .string(field) })
    }

    private func gaps(in report: DebugJSON) -> [String] {
        report["queryGaps"]?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    private func makeInput(ids: [String]) throws -> InboxDebugInput {
        let body = try fixture("inbox-debug-export.json")
        let items = try InboxNotificationsDecoder.decode(body).items
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let response = CapturedInboxResponse(
            source: .capture,
            capturedAt: generatedAt.addingTimeInterval(-60),
            operation: "LinUIInbox",
            cursor: nil,
            statusCode: 200,
            requestHeaders: [
                "Content-Type": "application/json",
                "Authorization": "Bearer lin_oauth_headertoken123",
            ],
            responseHeaders: [
                "Set-Cookie": "session=abc123cookie; Path=/",
                "X-RateLimit-Requests-Remaining": "4999",
            ],
            body: body
        )
        return InboxDebugInput(
            items: ids.compactMap { byID[$0] },
            cachedItems: items,
            responses: [response],
            captureEnabled: true,
            logLines: [
                "2027-01-15 07:59:00 [inbox] Poll failed with Authorization: Bearer lin_oauth_headertoken123",
                "2027-01-15 07:59:01 [github] token gho_LogLineToken1234567890abcd refreshed",
            ],
            app: app,
            workspaceID: "workspace-1",
            generatedAt: generatedAt
        )
    }
}

struct InboxResponseCaptureTests {
    private func response(_ cursor: String?) -> CapturedInboxResponse {
        CapturedInboxResponse(
            source: .capture,
            capturedAt: Date(timeIntervalSince1970: 0),
            operation: "LinUIInbox",
            cursor: cursor,
            statusCode: 200,
            body: Data("{}".utf8)
        )
    }

    @Test func keepsNothingWhileOff() async {
        let capture = InboxResponseCapture(capacity: 3)
        await capture.record(response(nil))
        #expect(await capture.responses.isEmpty)
    }

    @Test func keepsTheLastResponsesWhileOnAndDropsThemWhenTurnedOff() async {
        let capture = InboxResponseCapture(capacity: 2, isEnabled: true)
        for cursor in ["a", "b", "c"] {
            await capture.record(response(cursor))
        }
        #expect(await capture.responses.map(\.cursor) == ["b", "c"])
        await capture.setEnabled(false)
        #expect(await capture.responses.isEmpty)
    }

    @Test func clientCapturesPollsOnlyWhenEnabledAndRefetchesRaw() async throws {
        let body = try fixture("inbox-debug-export.json")
        let transport = DebugTransport(body: body)
        let capture = InboxResponseCapture()
        let client = LinearInboxClient(transport: transport, capture: capture)

        _ = try await client.fetchInbox()
        #expect(await capture.responses.isEmpty)

        await capture.setEnabled(true)
        let polled = try await client.fetchInbox()
        #expect(polled.items.count == 4)
        let captured = await capture.responses
        #expect(captured.count == 1)
        #expect(captured.first?.body == body)
        #expect(captured.first?.source == .capture)

        let refetched = try await client.fetchRawInbox()
        #expect(refetched.map(\.source) == [.refetch])
        #expect(refetched.first?.body == body)
        #expect(await capture.responses.count == 1)
    }
}

private actor DebugTransport: HTTPTransport {
    let body: Data

    init(body: Data) {
        self.body = body
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: 200,
                  httpVersion: "HTTP/1.1",
                  headerFields: [:]
              )
        else {
            throw URLError(.badURL)
        }
        return (body, response)
    }
}
