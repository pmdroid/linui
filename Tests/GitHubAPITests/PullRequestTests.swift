import Foundation
@testable import GitHubAPI
import Testing

struct PullRequestURLTests {
    @Test func parsesAPullRequestURL() throws {
        let ref = try #require(PullRequestURLParser
            .parse("https://github.com/northwind/atlas-sync/pull/1287"))
        #expect(ref.owner == "northwind")
        #expect(ref.repo == "atlas-sync")
        #expect(ref.number == 1287)
        #expect(ref.url.absoluteString == "https://github.com/northwind/atlas-sync/pull/1287")
        #expect(ref.pullsPath == "/repos/northwind/atlas-sync/pulls/1287")
    }

    @Test func acceptsFilesDiffQueryAndWWW() throws {
        let files = try #require(
            PullRequestURLParser.parse("https://github.com/northwind/atlas-sync/pull/1287/files")
        )
        let diff = try #require(
            PullRequestURLParser.parse("https://github.com/northwind/atlas-sync/pull/1287.diff")
        )
        let query = try #require(
            PullRequestURLParser.parse("https://www.github.com/northwind/atlas-sync/pull/1287?diff=split")
        )
        #expect(files == diff)
        #expect(query.number == 1287)
        #expect(query.url.host == "github.com")
    }

    @Test func rejectsNonPullURLs() {
        let rejected = [
            "https://github.com/northwind/atlas-sync/issues/1287",
            "https://gitlab.com/northwind/atlas-sync/pull/1287",
            "https://github.com/northwind/atlas-sync/pull/not-a-number",
            "https://github.com/northwind/pull/1287",
            "",
        ]
        for value in rejected {
            #expect(PullRequestURLParser.parse(value) == nil)
        }
    }
}

struct PullRequestFilesDecoderTests {
    @Test func decodesFilePatchesIncludingAMissingPatch() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/pull-files.json")
        let files = try PullRequestFilesDecoder.decode(Data(contentsOf: url))
        #expect(files.count == 2)
        #expect(files[0].filename == "Sources/Sync/ConflictResolver.swift")
        #expect(files[0].status == "modified")
        #expect(files[0].additions == 64)
        #expect(files[0].deletions == 12)
        #expect(files[0].patch?.contains("compare") == true)
        #expect(files[1].patch == nil)
        #expect(files[1].additions == 11)
        #expect(GitHubEndpoint.apiBase.host == "api.github.com")
        #expect(GitHubEndpoint.diffAccept == "application/vnd.github.diff")
    }

    @Test func malformedJSONThrows() {
        #expect(throws: GitHubDecodingError.self) {
            try PullRequestFilesDecoder.decode(Data("{".utf8))
        }
    }
}
