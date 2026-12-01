import Foundation
@testable import GitHubAPI
import Testing

struct ReviewDecodingTests {
    @Test func decodesPullRequestMetadata() throws {
        let pull = try PullRequestDetailsDecoder.metadata(fixture("pull.json"))
        #expect(pull.number == 1287)
        #expect(pull.title == "fix: resolve conflicts with vector clocks")
        #expect(pull.body.isEmpty)
        #expect(pull.state == .open)
        #expect(pull.author.login == "maya-chen")
        #expect(pull.author.avatarURL != nil)
        #expect(pull.headRef == "maya/vector-clocks")
        #expect(pull.baseRef == "main")
        #expect(pull.headSHA == "9f3c2e1")
        #expect(pull.changedFiles == 2)
        #expect(pull.url?.absoluteString == "https://github.com/northwind/atlas-sync/pull/1287")
    }

    @Test func pullRequestStateFollowsMergedClosedAndDraft() throws {
        func state(_ fields: String) throws -> PullRequestMetadata.State {
            let json = """
            {"number":1,"title":"t","state":"\(fields)","head":{"ref":"h"},"base":{"ref":"b"}}
            """
            return try PullRequestDetailsDecoder.metadata(Data(json.utf8)).state
        }
        #expect(try state("open\",\"draft\":true,\"x\":\"") == .draft)
        #expect(try state("closed") == .closed)
        #expect(try state("closed\",\"merged_at\":\"2026-11-30T10:00:00Z") == .merged)
        #expect(try state("open") == .open)
    }

    @Test func decodesReviewCommentsWithSidesRepliesAndGhosts() throws {
        let comments = try PullRequestDetailsDecoder.reviewComments(fixture("review-comments.json"))
        #expect(comments.count == 4)
        #expect(comments[0].anchor == PatchAnchor(side: .right, line: 42))
        #expect(comments[0].reviewID == 9001)
        #expect(comments[1].inReplyToID == 501)
        #expect(comments[1].author == .ghost)
        #expect(comments[2].anchor == nil)
        #expect(comments[2].side == .left)
        #expect(comments[2].originalLine == 12)
        #expect(comments[2].startLine == 10)
        #expect(comments[3].isFileLevel)
        #expect(comments[3].anchor == nil)
    }

    @Test func decodesReviewsAndSkipsUnknownStates() throws {
        let reviews = try PullRequestDetailsDecoder.reviews(fixture("reviews.json"))
        #expect(reviews.map(\.id) == [9001, 9002])
        #expect(reviews.map(\.state) == [.commented, .changesRequested])
        #expect(reviews[1].state.label == "requested changes")
        #expect(reviews[0].submittedAt != nil)
    }

    @Test func malformedBodiesThrowDecodingErrors() {
        #expect(throws: GitHubDecodingError.self) {
            try PullRequestDetailsDecoder.metadata(Data("[]".utf8))
        }
        #expect(throws: GitHubDecodingError.self) {
            try PullRequestDetailsDecoder.reviewComments(Data("{}".utf8))
        }
    }
}

struct ReviewThreadAnchoringTests {
    private let patch = "@@ -40,4 +40,5 @@\n context40\n-old41\n-old42\n+new41\n+new42\n+new43\n context43"
    private let path = "Sources/A.swift"

    private func comment(
        _ id: Int,
        line: Int?,
        side: DiffSide? = .right,
        replyTo: Int? = nil,
        subject: String = "line",
        path: String? = nil,
        minutes: Double = 0
    ) -> ReviewComment {
        ReviewComment(
            id: id,
            inReplyToID: replyTo,
            path: path ?? self.path,
            line: line,
            side: side,
            subjectType: subject,
            author: GitHubUser(login: "u\(id)"),
            body: "c\(id)",
            createdAt: Date(timeIntervalSince1970: 1_000_000 + minutes * 60)
        )
    }

    private func diff(_ comments: [ReviewComment]) -> PullRequestDiff {
        let file = PullRequestFile(
            filename: path,
            status: "modified",
            additions: 3,
            deletions: 2,
            patch: patch
        )
        return PullRequestDiff(PullRequestSnapshot(
            ref: SamplePullRequest.ref,
            metadata: PullRequestMetadata(
                number: 1,
                title: "t",
                state: .open,
                author: .ghost,
                headRef: "h",
                baseRef: "b"
            ),
            files: [file],
            comments: comments,
            reviews: []
        ))
    }

    /// The thread IDs that follow each line row, keyed by the line's text.
    private func placement(_ rows: [PatchRow]) -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        var lastLine = ""
        for row in rows {
            switch row.content {
            case let .line(line):
                lastLine = line.text
            case let .pair(left, right):
                lastLine = [left?.text, right?.text].compactMap(\.self).joined(separator: "|")
            case let .thread(thread):
                result[lastLine, default: []].append(thread.id)
            case .hunk:
                lastLine = ""
            case .draft, .composer:
                break
            }
        }
        return result
    }

    @Test func groupsRepliesUnderTheFirstCommentInTimeOrder() {
        let threads = ReviewThreading.threads([
            comment(3, line: 41, replyTo: 2, minutes: 3),
            comment(2, line: 41, replyTo: 1, minutes: 2),
            comment(1, line: 41, minutes: 1),
            comment(9, line: 42, replyTo: 999, minutes: 0),
        ])
        #expect(threads.map(\.id) == [9, 1])
        #expect(threads[1].comments.map(\.id) == [1, 2, 3])
    }

    @Test func rightSideCommentsAnchorToHeadLines() {
        let result = diff([comment(1, line: 42), comment(2, line: 44)])
        let rows = result.files[0].unifiedRows
        #expect(placement(rows) == ["new42": [1], "context43": [2]])
        #expect(result.files[0].lineThreadCount == 2)
    }

    @Test func leftSideCommentsAnchorToBaseLines() {
        let result = diff([comment(1, line: 41, side: .left), comment(2, line: 43, side: .left)])
        #expect(placement(result.files[0].unifiedRows) == ["old41": [1], "context43": [2]])
    }

    @Test func splitViewPairsChangesAndKeepsThreadsUnderTheirRow() {
        let file = diff([comment(1, line: 42, side: .left), comment(2, line: 43)]).files[0]
        let pairs = file.splitRows.compactMap { row -> String? in
            guard case let .pair(left, right) = row.content else {
                return nil
            }
            return "\(left?.text ?? "-")|\(right?.text ?? "-")"
        }
        #expect(pairs == [
            "context40|context40",
            "old41|new41",
            "old42|new42",
            "-|new43",
            "context43|context43",
        ])
        #expect(placement(file.splitRows) == ["old42|new42": [1], "new43": [2]])
        #expect(Set(file.splitRows.map(\.id)).count == file.splitRows.count)
        #expect(Set(file.unifiedRows.map(\.id)).count == file.unifiedRows.count)
    }

    @Test func outdatedFileLevelAndOutOfPatchCommentsAreKeptApart() {
        let result = diff([
            comment(1, line: nil),
            comment(2, line: nil, side: nil, subject: "file"),
            comment(3, line: 300),
            comment(4, line: 41, path: "Elsewhere.swift"),
        ])
        let file = result.files[0]
        #expect(file.outdatedThreads.map(\.id) == [1])
        #expect(file.fileThreads.map(\.id) == [2, 3])
        #expect(file.lineThreadCount == 0)
        #expect(file.threadCount == 3)
        #expect(result.otherThreads.map(\.id) == [4])
    }

    @Test func sampleCommentsLandOnTheirLines() throws {
        let result = PullRequestDiff(SamplePullRequest.snapshot())
        let resolver = try #require(result.files
            .first { $0.file.filename.hasSuffix("ConflictResolver.swift") })
        let placed = placement(resolver.unifiedRows)
        #expect(placed["        switch local.clock.compare(remote.clock) {"] == [501])
        #expect(placed["        // Last writer wins."] == [503])
        #expect(resolver.outdatedThreads.map(\.id) == [505])
        let thread = try #require(resolver.unifiedRows.lazy.compactMap { row -> ReviewThread? in
            if case let .thread(thread) = row.content, thread.id == 501 {
                return thread
            }
            return nil
        }.first)
        #expect(thread.comments.map(\.id) == [501, 502])
    }
}

struct LargePullRequestTests {
    @Test func sampleHasMoreThanFiftyFilesOfEveryKind() {
        let result = PullRequestDiff(SamplePullRequest.snapshot())
        #expect(result.files.count > 50)
        let kinds = Set(result.files.map { file -> String in
            switch file.content {
            case .hunks: "hunks"
            case .renamedWithoutChanges: "rename"
            case .binaryOrEmpty: "binary"
            case .patchTooLarge: "large"
            case .unreadable: "unreadable"
            }
        })
        #expect(kinds == ["hunks", "rename", "binary", "large"])
        #expect(result.reviews.count == 2)
    }

    /// 3,000 files is GitHub's cap. Building rows for all of them happens off
    /// the main thread, and has to stay well under a second.
    @Test func buildsThreeThousandFilesQuickly() {
        let body = (0 ..< 40).map { " line \($0)\n-old \($0)\n+new \($0)" }.joined(separator: "\n")
        let patch = "@@ -1,80 +1,80 @@\n" + body
        let files = (0 ..< 3000).map {
            PullRequestFile(
                filename: "f\($0).swift",
                status: "modified",
                additions: 40,
                deletions: 40,
                patch: patch
            )
        }
        var snapshot = SamplePullRequest.snapshot()
        snapshot.files = files
        let clock = ContinuousClock()
        var result: PullRequestDiff?
        let elapsed = clock.measure {
            result = PullRequestDiff(snapshot)
        }
        #expect(result?.files.count == 3000)
        #expect(result?.files.last?.unifiedRows.count == 121)
        #expect(elapsed < .seconds(5))
    }
}
