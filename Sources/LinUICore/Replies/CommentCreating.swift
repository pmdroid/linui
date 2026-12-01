import Foundation

/// Where a reply goes: an issue and the top-level comment of the thread.
public struct ReplyTarget: Hashable, Sendable {
    public var issueID: String
    /// The thread's top-level comment. Linear nests replies one level deep,
    /// so this is never a reply's ID.
    public var parentID: String

    public init(issueID: String, parentID: String) {
        self.issueID = issueID
        self.parentID = parentID
    }
}

/// Input for Linear's `commentCreate` mutation.
public struct NewComment: Equatable, Sendable {
    /// Client-chosen UUID. Linear accepts it as the comment's ID, so the
    /// optimistic row and the stored comment share one ID.
    public var id: String
    public var issueID: String
    public var parentID: String?
    /// Markdown, sent as typed.
    public var body: String

    public init(id: String, issueID: String, parentID: String?, body: String) {
        self.id = id
        self.issueID = issueID
        self.parentID = parentID
        self.body = body
    }
}

/// Creates one comment. The app uses `LinearCommentClient`; tests use fakes.
public protocol CommentCreating: Sendable {
    func createComment(_ comment: NewComment) async throws -> IssueComment
}

/// Accepts replies in the sample workspace after a short delay, as if a
/// server had stored them. Nothing leaves the machine.
public struct SampleCommentCreator: CommentCreating {
    private let delay: Duration

    public init(delay: Duration = .milliseconds(600)) {
        self.delay = delay
    }

    public func createComment(_ comment: NewComment) async throws -> IssueComment {
        try await Task.sleep(for: delay)
        return IssueComment(
            id: comment.id,
            body: comment.body,
            createdAt: Date(),
            url: nil,
            parentID: comment.parentID,
            author: SampleWorkspace.viewer
        )
    }
}
