import Foundation
import Observation

/// Reply drafts and sends for one window.
///
/// Drafts are keyed by `ReplyTarget`, not by the selected notification, so a
/// half-written reply is still there after switching notifications and
/// coming back. Two notifications about the same thread share one draft.
///
/// `send` inserts the reply into the thread right away. When Linear confirms
/// it, the row is swapped for the stored comment. When the send fails, the
/// row is removed, the text goes back into the draft, and `error(for:)`
/// explains what went wrong.
@MainActor
@Observable
public final class ReplyComposer {
    private var drafts: [ReplyTarget: String] = [:]
    private var errors: [ReplyTarget: String] = [:]
    /// Optimistic comment ID → its target, while the request is in flight.
    private var inFlight: [String: ReplyTarget] = [:]
    /// Replies sent from this window, per issue, oldest first. A loaded
    /// comment with the same ID wins over the local copy.
    private var sent: [String: [IssueComment]] = [:]

    private let creator: any CommentCreating
    private let author: Person
    private let now: @Sendable () -> Date
    private let makeID: @Sendable () -> String

    /// - Parameters:
    ///   - author: shown on optimistic rows until Linear returns the stored
    ///     comment with the real user.
    ///   - makeID: new comment IDs. Linear expects a UUID.
    public init(
        creator: any CommentCreating,
        author: Person = Person(id: "viewer", displayName: "You", avatarURL: nil),
        now: @escaping @Sendable () -> Date = { Date() },
        makeID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }
    ) {
        self.creator = creator
        self.author = author
        self.now = now
        self.makeID = makeID
    }

    /// Replies that go nowhere but look sent, for the sample workspace.
    public static func sample() -> ReplyComposer {
        ReplyComposer(creator: SampleCommentCreator(), author: SampleWorkspace.viewer)
    }

    // MARK: Drafts

    public func draft(for target: ReplyTarget) -> String {
        drafts[target] ?? ""
    }

    public func setDraft(_ text: String, for target: ReplyTarget) {
        if text.isEmpty {
            drafts[target] = nil
        } else if drafts[target] != text {
            drafts[target] = text
        }
    }

    /// The draft as a writable key path, for SwiftUI bindings:
    /// `$composer[draft: target]` with `@Bindable var composer`.
    public subscript(draft target: ReplyTarget) -> String {
        get { draft(for: target) }
        set { setDraft(newValue, for: target) }
    }

    public func error(for target: ReplyTarget) -> String? {
        errors[target]
    }

    public func dismissError(for target: ReplyTarget) {
        errors[target] = nil
    }

    /// True when the draft has something besides whitespace.
    public func canSend(_ target: ReplyTarget) -> Bool {
        !Self.trimmed(draft(for: target)).isEmpty
    }

    public func isSending(_ target: ReplyTarget) -> Bool {
        inFlight.values.contains(target)
    }

    /// True for an optimistic row Linear has not confirmed yet.
    public func isPending(commentID: String) -> Bool {
        inFlight[commentID] != nil
    }

    // MARK: Threads

    /// The issue's loaded comments plus replies sent from here that the
    /// loaded list does not include yet.
    public func comments(forIssue issueID: String, loaded: [IssueComment]) -> [IssueComment] {
        let local = sent[issueID] ?? []
        guard !local.isEmpty else {
            return loaded
        }
        let known = Set(loaded.map(\.id))
        return loaded + local.filter { !known.contains($0.id) }
    }

    public func threads(forIssue issueID: String, loaded: [IssueComment]) -> [CommentThread] {
        CommentThreading.threads(comments(forIssue: issueID, loaded: loaded))
    }

    // MARK: Sending

    /// Sends the draft for `target` as a reply.
    ///
    /// Clears the draft and inserts the reply at once, then waits for Linear.
    /// Call it from an unstructured `Task` so that switching notifications
    /// does not cancel the request.
    ///
    /// - Returns: true when Linear stored the reply; false when there was
    ///   nothing to send or the send failed (the draft is back, with an error).
    @discardableResult
    public func send(_ target: ReplyTarget) async -> Bool {
        let body = Self.trimmed(draft(for: target))
        guard !body.isEmpty else {
            return false
        }
        let id = makeID()
        let optimistic = IssueComment(
            id: id,
            body: body,
            createdAt: now(),
            url: nil,
            parentID: target.parentID,
            author: author
        )
        drafts[target] = nil
        errors[target] = nil
        sent[target.issueID, default: []].append(optimistic)
        inFlight[id] = target

        do {
            let request = NewComment(id: id, issueID: target.issueID, parentID: target.parentID, body: body)
            let stored = try await creator.createComment(request)
            replace(id, in: target.issueID, with: stored)
            inFlight[id] = nil
            return true
        } catch {
            sent[target.issueID]?.removeAll { $0.id == id }
            inFlight[id] = nil
            restore(body, for: target)
            errors[target] = Self.message(for: error)
            return false
        }
    }

    private func replace(_ id: String, in issueID: String, with stored: IssueComment) {
        guard var local = sent[issueID], let index = local.firstIndex(where: { $0.id == id }) else {
            return
        }
        local[index] = stored
        sent[issueID] = local
    }

    /// Puts a failed reply back. Text typed while it was sending is kept
    /// after it instead of being overwritten.
    private func restore(_ body: String, for target: ReplyTarget) {
        let typedSince = draft(for: target)
        drafts[target] = Self.trimmed(typedSince).isEmpty ? body : body + "\n\n" + typedSince
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func message(for error: any Error) -> String {
        if let limited = error as? RateLimitedError {
            if let seconds = limited.retryAfter, seconds > 0 {
                return "Linear is rate limiting requests. Try again in \(Int(seconds.rounded(.up))) s."
            }
            return "Linear is rate limiting requests. Try again in a minute."
        }
        if let localized = error as? any LocalizedError, let description = localized.errorDescription,
           !description.isEmpty
        {
            return "Reply not sent: \(description)"
        }
        if let urlError = error as? URLError {
            return "Reply not sent: \(urlError.localizedDescription)"
        }
        return "Reply not sent. Try again."
    }
}
