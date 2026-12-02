import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

struct PullRequestLinksTests {
    @Test func requestPostsCanonicalURLsInOneQuery() throws {
        let keys = [
            PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 1287),
            PullRequestKey(owner: "northwind", repo: "billing", number: 442),
        ]
        let request = try PullRequestLinksQuery.request(for: keys)
        #expect(request.url == LinearEndpoint.graphql)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")

        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let variables = try #require(json["variables"] as? [String: Any])
        #expect(variables["urls"] as? [String] == [
            "https://github.com/northwind/atlas-sync/pull/1287",
            "https://github.com/northwind/billing/pull/442",
        ])
        #expect(variables["first"] as? Int == 250)
        let query = try #require(json["query"] as? String)
        #expect(query.contains("attachments(filter: { url: { in: $urls } }, first: $first)"))
    }

    @Test func decoderGroupsIssuesByPullRequestAndSkipsOtherLinks() throws {
        let links = try PullRequestLinksDecoder.decode(linksFixture())
        #expect(links.count == 2)
        #expect(links.map(\.issue.identifier) == ["ARC-482", "ARC-490"])
        #expect(links[0].issue.projectName == "Atlas Sync")
        #expect(links[0].issue.priority == 2)
        #expect(links[0].issue.priorityLabel == "High")
        #expect(links[0].issue.url?.absoluteString == "https://linear.app/northwind/issue/ARC-482")
        #expect(links[1].issue.projectID == nil)

        let grouped = ReviewQueueBuilder.issuesByPullRequest(links)
        let key = PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 1287)
        #expect(grouped[key]?.map(\.identifier) == ["ARC-482", "ARC-490"])
    }

    @Test func graphQLErrorsAndMalformedBodiesThrow() {
        #expect(throws: LinearDecodingError(message: "Authentication required")) {
            try PullRequestLinksDecoder
                .decode(Data(#"{"errors":[{"message":"Authentication required"}]}"#.utf8))
        }
        #expect(throws: LinearDecodingError.self) {
            try PullRequestLinksDecoder.decode(Data("{".utf8))
        }
    }

    @Test func linkerBatchesFiftyPullRequestsPerQuery() async throws {
        let counter = RequestCounter()
        let linker = LinearPullRequestLinker(transport: ClosureTransport { request in
            await counter.record(request)
            let response = try #require(HTTPURLResponse(
                url: LinearEndpoint.graphql,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            ))
            return (Data(#"{"data":{"attachments":{"nodes":[]}}}"#.utf8), response)
        })
        let keys = (1 ... 120).map { PullRequestKey(owner: "northwind", repo: "atlas", number: $0) }
        _ = try await linker.links(for: keys)
        #expect(await counter.urlCounts == [50, 50, 20])

        let offline = LinearPullRequestLinker(transport: ClosureTransport { _ in
            throw URLError(.notConnectedToInternet)
        })
        let none = try await offline.links(for: [])
        #expect(none.isEmpty)
    }

    @Test func linkerThrowsOnAnHTTPError() async {
        let linker = LinearPullRequestLinker(transport: ClosureTransport { _ in
            let response = try #require(HTTPURLResponse(
                url: LinearEndpoint.graphql,
                statusCode: 429,
                httpVersion: nil,
                headerFields: nil
            ))
            return (Data(), response)
        })
        await #expect(throws: LinearDecodingError.self) {
            _ = try await linker.links(for: [PullRequestKey(owner: "o", repo: "r", number: 1)])
        }
    }
}

private struct ClosureTransport: HTTPTransport {
    let respond: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    init(_ respond: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        self.respond = respond
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await respond(request)
    }
}

private actor RequestCounter {
    private(set) var urlCounts: [Int] = []

    func record(_ request: URLRequest) {
        guard let body = request.httpBody,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let variables = json["variables"] as? [String: Any],
              let urls = variables["urls"] as? [String]
        else {
            return
        }
        urlCounts.append(urls.count)
    }
}

private func linksFixture(file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/pull-request-links.json")
    return try Data(contentsOf: url)
}
