import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct IssueDetailThreadDecodingTests {
    @Test func commentsKeepThreadsResolutionAndAuthors() throws {
        let issue = try IssueDetailDecoder.decode(issueFixture())
        let threads = issue.commentThreads
        #expect(threads.map(\.id) == ["c-parent", "c-bot", "c-slack"])
        #expect(threads[0].replies.map(\.id) == ["c-reply"])
        #expect(threads[0].isResolved)
        #expect(threads[0].root?.resolvedBy?.displayName == "Jonas Weber")
        #expect(threads[0].replies[0].editedAt != nil)
        #expect(issue.comment(id: "c-bot")?.author.displayName == "GitHub")
        #expect(issue.comment(id: "c-bot")?.author.avatarURL?.host == "avatars.example")
        #expect(issue.comment(id: "c-slack")?.author.displayName == "Sam (Slack)")
    }

    @Test func legacyParentObjectStillThreads() throws {
        let payload = Data(#"""
        {"data":{"issue":{"id":"i","identifier":"A-1","title":"T","url":"https://linear.app/x/issue/A-1",
        "comments":{"nodes":[
          {"id":"root","body":"r","createdAt":"2026-11-28T18:00:00Z"},
          {"id":"reply","body":"p","createdAt":"2026-11-28T19:00:00Z","parent":{"id":"root"}}
        ]}}}}
        """#.utf8)
        let response = try IssueDetailDecoder.decodeResponse(payload)
        #expect(response.detail.commentThreads.map(\.replies.count) == [1])
        #expect(response.comments == .complete)
        #expect(response.detail.comment(id: "root")?.author.displayName == "Linear")
    }

    @Test func relationsReadBothDirections() throws {
        let issue = try IssueDetailDecoder.decode(issueFixture())
        let labels = issue.sortedRelations.map { "\($0.label) \($0.issue.identifier)" }
        #expect(labels == ["Blocked by ARC-470", "Blocks ARC-490"])
        #expect(issue.relations.first?.issue.url?
            .absoluteString == "https://linear.app/northwind/issue/ARC-490")
        #expect(issue.relations.first?.issue.stateType == "unstarted")
    }

    @Test func githubAttachmentBecomesALinkedPullRequest() throws {
        let issue = try IssueDetailDecoder.decode(issueFixture())
        #expect(issue.attachments.map(\.id) == ["att-pr", "att-slack"])
        let pullRequest = try #require(issue.linkedPullRequests.first)
        #expect(issue.linkedPullRequests.count == 1)
        #expect(pullRequest.reference == "northwind/atlas-sync#1287")
        #expect(pullRequest.status == .draft)
        #expect(pullRequest.reviewDecisionLabel == "Changes requested")
        #expect(pullRequest.targetBranch == "main")
        #expect(issue.otherAttachments.map(\.title) == ["Beta feedback thread"])
    }

    @Test func unexpectedMetadataShapesAreIgnored() throws {
        let payload = Data(#"""
        {"data":{"issue":{"id":"i","identifier":"A-1","title":"T","url":"https://linear.app/x/issue/A-1",
        "attachments":{"nodes":[
          {"id":"a","title":"PR","url":"https://github.com/o/r/pull/9","sourceType":"github","metadata":[1,2]},
          {"id":"b","title":"PR","url":"https://github.com/o/r/pull/10","sourceType":"github",
           "metadata":{"number":"11","status":7,"draft":"yes","repo":""}},
          {"id":"c","title":"PR","url":"https://github.com/o/r/pull/12","sourceType":"github",
           "metadata":{"number":13.0}}
        ]}}}}
        """#.utf8)
        let pulls = try IssueDetailDecoder.decode(payload).linkedPullRequests
        #expect(pulls.map(\.number) == [9, 11, 13])
        #expect(pulls.map(\.repository) == ["o/r", "o/r", "o/r"])
        #expect(pulls.map(\.status) == [.unknown, .unknown, .unknown])
    }

    @Test func graphQLErrorWithoutAnIssueIsReported() {
        let payload = Data(#"{"data":{"issue":null},"errors":[{"message":"Entity not found: Issue"}]}"#.utf8)
        #expect(throws: LinearDecodingError(message: "Entity not found: Issue")) {
            try IssueDetailDecoder.decode(payload)
        }
        #expect(LinearDecodingError(message: "x").errorDescription == "x")
    }

    @Test func commentsPageDecodes() throws {
        let page = try IssueCommentsPageDecoder.decode(commentsPage(ids: ["c3", "c4"], next: "cursor-3"))
        #expect(page.comments.map(\.id) == ["c3", "c4"])
        #expect(page.pageInfo == CommentPageInfo(hasNextPage: true, endCursor: "cursor-3"))
        #expect(throws: LinearDecodingError.self) {
            try IssueCommentsPageDecoder.decode(Data(#"{"data":{"issue":{"id":"i"}}}"#.utf8))
        }
    }
}

struct IssueDetailQueryTests {
    @Test func issueQueryStaysUnderTheComplexityCap() {
        let estimate = GraphQLComplexity.estimate(IssueDetailQuery.issueDocument)
        // The local Linear mock (Finear) reported X-Complexity 1235 for this document.
        #expect(estimate > 1000)
        #expect(estimate < GraphQLComplexity.limit / 4)
        #expect(GraphQLComplexity.estimate(IssueDetailQuery.commentsDocument) < GraphQLComplexity.limit / 8)
    }

    @Test func issueQuerySelectsEveryFieldThePaneShows() {
        let document = IssueDetailQuery.issueDocument
        for field in [
            "identifier", "description", "priority", "dueDate", "branchName", "state {", "assignee {",
            "labels(", "project {", "cycle {", "comments(first: 100", "parentId", "resolvedAt",
            "relations(", "inverseRelations(", "attachments(", "sourceType", "metadata", "url",
            "agentSession { id }",
        ] {
            #expect(document.contains(field), "missing \(field)")
        }
        #expect(!document.contains("children"))
        let request = IssueDetailQuery.comments(issueID: "i", after: "c")
        #expect(request.variables == ["id": "i", "after": "c"])
        #expect(request.query.contains("after: $after"))
    }

    @Test func estimatorFollowsLinearsRule() {
        // Connection 10 + 10 nodes × 0.1 scalar.
        #expect(GraphQLComplexity.estimate("{ issues(first: 10) { nodes { id } } }") == 11)
        // Default page of 50, an object per node, and a scalar on each.
        #expect(GraphQLComplexity.estimate("{ issues { nodes { state { name } } } }") == 105)
        // Nested connections multiply: 10 + 10 × (5 + 5 × 0.1).
        #expect(GraphQLComplexity
            .estimate("{ a(first: 10) { nodes { b(first: 5) { nodes { id } } } } }") == 65)
        #expect(GraphQLComplexity.estimate(
            "query Q($n: Int) { x: issues(first: $n) { nodes { id } } }",
            variables: ["n": 20]
        ) == 22)
        #expect(GraphQLComplexity.estimate("query { viewer { id name } }") == 2)
    }

    @Test func requestEncodesAsGraphQLJSON() throws {
        let data = try JSONEncoder().encode(IssueDetailQuery.issue(id: "issue-1"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["operationName"] as? String == "IssueDetail")
        #expect((object["variables"] as? [String: String])?["id"] == "issue-1")
        #expect((object["query"] as? String)?.hasPrefix("query IssueDetail(") == true)
    }
}

struct LinearIssueDetailFetcherTests {
    @Test func pagesThroughCommentsBeyondTheFirstHundred() async throws {
        let transport = StubTransport { request in
            switch request.variables["after"] {
            case nil:
                try issueFixture()
            case "comments-cursor-1":
                commentsPage(ids: ["c-reply", "c-page-2"], next: "comments-cursor-2")
            default:
                commentsPage(ids: ["c-page-3"], next: nil)
            }
        }
        let issue = try await LinearIssueDetailFetcher(transport: transport).fetchIssue(id: "ARC-482")
        #expect(issue.comments.map(\.id) == [
            "c-parent",
            "c-reply",
            "c-bot",
            "c-slack",
            "c-page-2",
            "c-page-3",
        ])
        let requests = transport.requests
        #expect(requests.map(\.operationName) == ["IssueDetail", "IssueComments", "IssueComments"])
        #expect(requests[0].variables == ["id": "ARC-482"])
        // Follow-up pages use the canonical id the first response returned.
        #expect(requests[1].variables == ["id": "issue-1", "after": "comments-cursor-1"])
        #expect(requests[2].variables["after"] == "comments-cursor-2")
    }

    @Test func stopsAtThePageLimitAndOnARepeatedCursor() async throws {
        let endless = StubTransport { request in
            request.variables["after"] == nil
                ? try issueFixture()
                : commentsPage(ids: [UUID().uuidString], next: "comments-cursor-1")
        }
        _ = try await LinearIssueDetailFetcher(transport: endless, maximumCommentPages: 5).fetchIssue(id: "i")
        // The second page repeats the cursor it was asked for, so paging stops there.
        #expect(endless.requests.count == 2)

        let capped = StubTransport { request in
            let page = Int(request.variables["after"]?.split(separator: "-").last ?? "0") ?? 0
            return request.variables["after"] == nil
                ? try issueFixture()
                : commentsPage(ids: ["p\(page)"], next: "cursor-\(page + 1)")
        }
        _ = try await LinearIssueDetailFetcher(transport: capped, maximumCommentPages: 3).fetchIssue(id: "i")
        #expect(capped.requests.count == 3)
    }

    @Test func errorsMatchTheOtherLinearClients() async {
        let complex = StubTransport(status: 400) { _ in
            Data(#"{"errors":[{"message":"Query too complex","extensions":{"code":"COMPLEXITY"}}]}"#.utf8)
        }
        await #expect(throws: LinearHTTPError(statusCode: 400, message: "Query too complex")) {
            try await LinearIssueDetailFetcher(transport: complex).fetchIssue(id: "i")
        }

        let limited = StubTransport(status: 429, headers: ["Retry-After": "30"]) { _ in Data("{}".utf8) }
        await #expect(throws: RateLimitedError.self) {
            try await LinearIssueDetailFetcher(transport: limited).fetchIssue(id: "i")
        }

        let missing = StubTransport { _ in
            Data(#"{"data":{"issue":null},"errors":[{"message":"Entity not found: Issue"}]}"#.utf8)
        }
        await #expect(throws: LinearDecodingError(message: "Entity not found: Issue")) {
            try await LinearIssueDetailFetcher(transport: missing).fetchIssue(id: "i")
        }
    }

    @Test func requestIsAGraphQLPost() throws {
        let fetcher = LinearIssueDetailFetcher(transport: StubTransport { _ in Data() })
        let request = try fetcher.makeRequest(IssueDetailQuery.issue(id: "issue-1"))
        #expect(request.httpMethod == "POST")
        #expect(request.url == LinearEndpoint.graphql)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(try SentOperation(request).variables == ["id": "issue-1"])
    }

    @Test func graphQLErrorBodyMessageIsRead() {
        let body = Data(#"{"errors":[{"message":"Query too complex","extensions":{"code":"COMPLEXITY"}}]}"#
            .utf8)
        #expect(GraphQLErrorBody.firstMessage(in: body) == "Query too complex")
        #expect(GraphQLErrorBody.firstMessage(in: Data("nope".utf8)) == nil)
    }
}

/// The operation a request carries, read back from its JSON body.
private struct SentOperation: Decodable {
    var operationName: String
    var variables: [String: String]

    init(_ request: URLRequest) throws {
        self = try JSONDecoder().decode(SentOperation.self, from: request.httpBody ?? Data())
    }
}

/// Answers each GraphQL request from `respond`, and records what was sent.
private final class StubTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [SentOperation] = []
    private let status: Int
    private let headers: [String: String]
    private let respond: @Sendable (SentOperation) throws -> Data

    init(
        status: Int = 200,
        headers: [String: String] = [:],
        _ respond: @escaping @Sendable (SentOperation) throws -> Data
    ) {
        self.status = status
        self.headers = headers
        self.respond = respond
    }

    var requests: [SentOperation] {
        lock.withLock { recorded }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let operation = try SentOperation(request)
        lock.withLock { recorded.append(operation) }
        let response = try #require(HTTPURLResponse(
            url: request.url ?? LinearEndpoint.graphql,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers.merging(["Content-Type": "application/json"]) { first, _ in first }
        ))
        return try (respond(operation), response)
    }
}

private func commentsPage(ids: [String], next: String?) -> Data {
    let nodes = ids.enumerated().map { index, id in
        """
        {"id":"\(id)","body":"b","createdAt":"2026-11-30T1\(index):00:00Z","parentId":null,
         "user":{"id":"u","displayName":"U","avatarUrl":null}}
        """
    }
    let cursor = next.map { "\"\($0)\"" } ?? "null"
    return Data("""
    {"data":{"issue":{"id":"issue-1","comments":{
      "pageInfo":{"hasNextPage":\(next != nil),"endCursor":\(cursor)},
      "nodes":[\(nodes.joined(separator: ","))]}}}}
    """.utf8)
}

private func issueFixture(file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
        .appendingPathComponent("issue.json")
    return try Data(contentsOf: url)
}
