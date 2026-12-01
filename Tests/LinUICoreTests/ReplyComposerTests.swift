import Foundation
import LinUICore
import Testing

@MainActor
struct ReplyComposerTests {
    private let thread = ReplyTarget(issueID: "issue-1", parentID: "c-root")
    private let otherThread = ReplyTarget(issueID: "issue-2", parentID: "c-other")

    @Test func draftsStayWithTheirThreadWhenSwitchingNotifications() {
        let composer = makeComposer(FakeCommentCreator())
        composer.setDraft("Looks right to me", for: thread)
        // Switching to another notification edits a different thread's draft.
        composer.setDraft("Unrelated", for: otherThread)
        #expect(composer.draft(for: thread) == "Looks right to me")
        #expect(composer.draft(for: otherThread) == "Unrelated")

        composer.setDraft("", for: otherThread)
        #expect(composer.draft(for: otherThread).isEmpty)
        composer.setDraft(" \n ", for: otherThread)
        #expect(!composer.canSend(otherThread))
        #expect(composer.canSend(thread))
    }

    @Test func draftSubscriptIsAWritableKeyPathForBindings() {
        let composer = makeComposer(FakeCommentCreator())
        let path: ReferenceWritableKeyPath<ReplyComposer, String> = \.[draft: thread]
        composer[keyPath: path] = "Typed in the box"
        #expect(composer.draft(for: thread) == "Typed in the box")
        #expect(composer[draft: thread] == "Typed in the box")
    }

    @Test func blankDraftSendsNothing() async {
        let creator = FakeCommentCreator()
        let composer = makeComposer(creator)
        composer.setDraft("   ", for: thread)
        #expect(await composer.send(thread) == false)
        #expect(await creator.requests.isEmpty)
    }

    @Test func sendInsertsTheReplyAtOnceThenSwapsInTheStoredComment() async throws {
        let creator = FakeCommentCreator(holds: true)
        let composer = makeComposer(creator)
        let loaded = [comment("c-root", minute: 1)]
        composer.setDraft("  **Ship it** \n", for: thread)

        let sending = Task { await composer.send(thread) }
        await creator.waitForRequest()

        #expect(composer.draft(for: thread).isEmpty)
        #expect(composer.isSending(thread))
        #expect(!composer.isSending(otherThread))
        let optimistic = try #require(composer.comments(forIssue: "issue-1", loaded: loaded).last)
        #expect(optimistic.id == "local-1")
        #expect(optimistic.body == "**Ship it**")
        #expect(optimistic.parentID == "c-root")
        #expect(optimistic.author.displayName == "You")
        #expect(composer.isPending(commentID: "local-1"))
        #expect(composer.threads(forIssue: "issue-1", loaded: loaded).map(\.id) == ["c-root"])
        #expect(composer.comments(forIssue: "issue-2", loaded: []).isEmpty)

        let request = try #require(await creator.requests.first)
        #expect(request == NewComment(
            id: "local-1",
            issueID: "issue-1",
            parentID: "c-root",
            body: "**Ship it**"
        ))

        await creator.release()
        #expect(await sending.value)
        #expect(!composer.isSending(thread))
        #expect(!composer.isPending(commentID: "local-1"))
        let stored = try #require(composer.comments(forIssue: "issue-1", loaded: loaded).last)
        #expect(stored.author.displayName == "Pascal M.")
        #expect(stored.url != nil)
        #expect(composer.error(for: thread) == nil)
    }

    @Test func loadedCommentReplacesTheLocalCopy() async {
        let composer = makeComposer(FakeCommentCreator())
        composer.setDraft("Done", for: thread)
        #expect(await composer.send(thread))

        let refreshed = [comment("c-root", minute: 1), comment("local-1", minute: 2, parent: "c-root")]
        #expect(composer.comments(forIssue: "issue-1", loaded: refreshed).map(\.id) == ["c-root", "local-1"])
    }

    @Test func failedSendKeepsTheDraftAndShowsTheError() async {
        let creator =
            FakeCommentCreator(failures: [FakeError(text: "Comment parent must belong to same issue")])
        let composer = makeComposer(creator)
        composer.setDraft("Merging now", for: thread)

        #expect(await composer.send(thread) == false)
        #expect(composer.draft(for: thread) == "Merging now")
        #expect(composer.error(for: thread) == "Reply not sent: Comment parent must belong to same issue")
        #expect(composer.error(for: otherThread) == nil)
        #expect(composer.comments(forIssue: "issue-1", loaded: []).isEmpty)
        #expect(!composer.isSending(thread))

        // Retrying sends the same text and clears the error.
        #expect(await composer.send(thread))
        #expect(composer.error(for: thread) == nil)
        #expect(await creator.requests.map(\.body) == ["Merging now", "Merging now"])
        #expect(await creator.requests.map(\.id) == ["local-1", "local-2"])
    }

    @Test func textTypedWhileAFailedSendWasInFlightIsKept() async {
        let creator = FakeCommentCreator(holds: true, failures: [URLError(.notConnectedToInternet)])
        let composer = makeComposer(creator)
        composer.setDraft("First thought", for: thread)

        let sending = Task { await composer.send(thread) }
        await creator.waitForRequest()
        composer.setDraft("Second thought", for: thread)
        await creator.release()

        #expect(await sending.value == false)
        #expect(composer.draft(for: thread) == "First thought\n\nSecond thought")
        #expect(composer.error(for: thread)?.hasPrefix("Reply not sent") == true)
        composer.dismissError(for: thread)
        #expect(composer.error(for: thread) == nil)
    }

    @Test func rateLimitedSendSaysWhenToRetry() async {
        let creator = FakeCommentCreator(failures: [RateLimitedError(retryAfter: 41.2, snapshot: nil)])
        let composer = makeComposer(creator)
        composer.setDraft("Hi", for: thread)
        await composer.send(thread)
        #expect(composer.error(for: thread) == "Linear is rate limiting requests. Try again in 42 s.")
        #expect(composer.draft(for: thread) == "Hi")
    }

    private func makeComposer(_ creator: FakeCommentCreator) -> ReplyComposer {
        let counter = Counter()
        return ReplyComposer(
            creator: creator,
            now: { Date(timeIntervalSince1970: 1_800_000_000) },
            makeID: { "local-\(counter.next())" }
        )
    }
}

struct FakeError: LocalizedError {
    var text: String
    var errorDescription: String? {
        text
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

/// Records requests and answers with the stored comment, or the next queued
/// failure. With `holds`, each request waits for `release()`.
actor FakeCommentCreator: CommentCreating {
    private(set) var requests: [NewComment] = []
    private var failures: [any Error]
    private let holds: Bool
    private var gate: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?

    init(holds: Bool = false, failures: [any Error] = []) {
        self.holds = holds
        self.failures = failures
    }

    func createComment(_ comment: NewComment) async throws -> IssueComment {
        requests.append(comment)
        arrival?.resume()
        arrival = nil
        if holds {
            await withCheckedContinuation { gate = $0 }
        }
        if !failures.isEmpty {
            throw failures.removeFirst()
        }
        return IssueComment(
            id: comment.id,
            body: comment.body,
            createdAt: Date(timeIntervalSince1970: 1_800_000_060),
            url: URL(string: "https://linear.app/northwind/issue/ARC-482#comment-\(comment.id)"),
            parentID: comment.parentID,
            author: Person(id: "pascal", displayName: "Pascal M.", avatarURL: nil)
        )
    }

    /// Returns once a request has arrived (and, with `holds`, is waiting).
    func waitForRequest() async {
        if !requests.isEmpty {
            return
        }
        await withCheckedContinuation { arrival = $0 }
    }

    func release() {
        gate?.resume()
        gate = nil
    }
}
