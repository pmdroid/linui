import Foundation
import Observation

/// The open comment editor: a new comment on a diff line, or a reply to a
/// thread.
public enum ReviewComposerTarget: Equatable, Hashable, Sendable {
    case line(path: String, anchor: PatchAnchor)
    case reply(threadID: Int)
}

/// The pending review for one pull request window: inline comment and
/// reply drafts, the summary, and submitting them.
///
/// Every change is saved to `ReviewDraftStore` at once, so drafts survive a
/// restart. Submitting posts the thread replies first, then the review with
/// its inline comments. Each step that succeeds removes its drafts; a
/// failure stops there and keeps the rest, with the reason in `phase`.
@MainActor
@Observable
public final class PullRequestReviewComposer {
    public enum Phase: Equatable, Sendable {
        case idle
        case submitting(ReviewEvent)
        case failed(ReviewSubmitError)
        case submitted(ReviewEvent)
    }

    public let ref: PullRequestRef
    public private(set) var draft: PullRequestReviewDraft
    public private(set) var phase: Phase = .idle
    /// The comment editor that is open, if any. One at a time, as on GitHub.
    public var editing: ReviewComposerTarget?

    @ObservationIgnored private let store: ReviewDraftStore
    @ObservationIgnored private let submitter: any PullRequestReviewSubmitting
    @ObservationIgnored private let now: () -> Date

    public init(
        ref: PullRequestRef,
        store: ReviewDraftStore = ReviewDraftStore(),
        submitter: any PullRequestReviewSubmitting,
        now: @escaping () -> Date = { Date() }
    ) {
        self.ref = ref
        self.store = store
        self.submitter = submitter
        self.now = now
        draft = store.draft(for: ref)
    }

    // MARK: Drafts

    public var summary: String {
        get { draft.summary }
        set { update { $0.summary = newValue } }
    }

    /// The submit button to highlight, from an applied review suggestion.
    /// Pressing any button still submits as that button's event.
    public var preferredEvent: ReviewEvent? {
        get { draft.event }
        set { update { $0.event = newValue } }
    }

    public var isSubmitting: Bool {
        if case .submitting = phase {
            return true
        }
        return false
    }

    public func comments(in path: String) -> [DraftReviewComment] {
        draft.comments.filter { $0.path == path }
    }

    public func replies(to threadID: Int) -> [DraftThreadReply] {
        draft.replies.filter { $0.threadID == threadID }
    }

    /// The anchor of the line editor open in `path`, if any.
    public func editingAnchor(in path: String) -> PatchAnchor? {
        if case let .line(editingPath, anchor) = editing, editingPath == path {
            return anchor
        }
        return nil
    }

    /// Opens the editor for a new comment on `line`, clicked in `column`.
    public func startComment(on line: PatchLine, in column: DiffColumn, path: String) {
        guard let anchor = line.commentAnchor(in: column) else {
            return
        }
        editing = .line(path: path, anchor: anchor)
    }

    public func startReply(to threadID: Int) {
        editing = .reply(threadID: threadID)
    }

    public func cancelEditing() {
        editing = nil
    }

    /// Adds a pending comment. A blank body adds nothing.
    @discardableResult
    public func addComment(_ body: String, path: String, anchor: PatchAnchor) -> DraftReviewComment? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        editing = nil
        guard !text.isEmpty else {
            return nil
        }
        let comment = DraftReviewComment(path: path, anchor: anchor, body: text, createdAt: now())
        update { $0.comments.append(comment) }
        return comment
    }

    /// Adds a pending reply. A blank body adds nothing.
    @discardableResult
    public func addReply(_ body: String, to thread: ReviewThread) -> DraftThreadReply? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        editing = nil
        guard !text.isEmpty else {
            return nil
        }
        let reply = DraftThreadReply(threadID: thread.id, path: thread.path, body: text, createdAt: now())
        update { $0.replies.append(reply) }
        return reply
    }

    /// Adds a pending comment without touching the open editor, for a
    /// suggested comment the user accepts. A blank body adds nothing.
    @discardableResult
    public func addDraft(_ body: String, path: String, anchor: PatchAnchor) -> DraftReviewComment? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return nil
        }
        let comment = DraftReviewComment(path: path, anchor: anchor, body: text, createdAt: now())
        update { $0.comments.append(comment) }
        return comment
    }

    /// Replaces a pending comment's text. A blank body discards it.
    public func updateComment(_ id: DraftReviewComment.ID, body: String) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        update { draft in
            guard let index = draft.comments.firstIndex(where: { $0.id == id }) else {
                return
            }
            if text.isEmpty {
                draft.comments.remove(at: index)
            } else {
                draft.comments[index].body = text
            }
        }
    }

    /// Replaces a pending reply's text. A blank body discards it.
    public func updateReply(_ id: DraftThreadReply.ID, body: String) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        update { draft in
            guard let index = draft.replies.firstIndex(where: { $0.id == id }) else {
                return
            }
            if text.isEmpty {
                draft.replies.remove(at: index)
            } else {
                draft.replies[index].body = text
            }
        }
    }

    public func discardComment(_ id: DraftReviewComment.ID) {
        update { $0.comments.removeAll { $0.id == id } }
    }

    public func discardReply(_ id: DraftThreadReply.ID) {
        update { $0.replies.removeAll { $0.id == id } }
    }

    /// Discards the summary and every pending comment and reply.
    public func discardAll() {
        editing = nil
        update { $0 = PullRequestReviewDraft() }
        phase = .idle
    }

    public func dismissStatus() {
        if !isSubmitting {
            phase = .idle
        }
    }

    // MARK: Submitting

    /// Pending replies to threads that are not in `diff`.
    public func orphanedReplies(in diff: PullRequestDiff) -> [DraftThreadReply] {
        let threadIDs = Set(diff.allThreads.map(\.id))
        return draft.replies.filter { !threadIDs.contains($0.threadID) }
    }

    /// Why `event` can't be submitted yet, checked without calling GitHub.
    public func problem(submitting event: ReviewEvent, against diff: PullRequestDiff) -> ReviewSubmitError? {
        let unplaced = diff.unplacedComments(draft.comments).count
        if unplaced > 0 {
            return .linesNotInDiff(count: unplaced)
        }
        if event == .requestChanges, draft.trimmedSummary.isEmpty {
            return .summaryRequired
        }
        if event == .comment, draft.isEmpty {
            return .emptyReview
        }
        return nil
    }

    /// Submits the pending review as `event` against the diff on screen.
    ///
    /// The head commit is checked first: if commits were pushed since the
    /// diff loaded, nothing is sent and the drafts stay. Returns true when
    /// everything was submitted, so the caller can reload the pull request.
    @discardableResult
    public func submit(_ event: ReviewEvent, against diff: PullRequestDiff) async -> Bool {
        guard !isSubmitting else {
            return false
        }
        if let problem = problem(submitting: event, against: diff) {
            phase = .failed(problem)
            return false
        }
        phase = .submitting(event)
        do throws(ReviewSubmitError) {
            let head = try await submitter.headSHA(of: ref)
            if let loaded = diff.metadata.headSHA, let head, head != loaded {
                throw .staleCommit(detail: nil)
            }
            for reply in draft.replies {
                _ = try await submitter.reply(reply.body, toThread: reply.threadID, on: ref)
                update { $0.replies.removeAll { $0.id == reply.id } }
            }
            // Replies alone don't need a review: "Comment" with only replies
            // posts just the replies.
            if event != .comment || !draft.trimmedSummary.isEmpty || !draft.comments.isEmpty {
                let submission = ReviewSubmission(
                    event: event,
                    body: draft.trimmedSummary,
                    commitID: diff.metadata.headSHA,
                    comments: draft.comments
                )
                _ = try await submitter.submitReview(submission, on: ref)
                let sent = Set(submission.comments.map(\.id))
                update { draft in
                    draft.summary = ""
                    draft.event = nil
                    draft.comments.removeAll { sent.contains($0.id) }
                }
            }
            phase = .submitted(event)
            return true
        } catch {
            phase = .failed(error)
            return false
        }
    }

    private func update(_ change: (inout PullRequestReviewDraft) -> Void) {
        change(&draft)
        store.save(draft, for: ref)
    }
}
