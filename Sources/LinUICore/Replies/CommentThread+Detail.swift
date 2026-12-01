import Foundation

/// What the issue detail pane reads from a thread besides its comments.
public extension CommentThread {
    /// The top-level comment, or nil when only replies to it were loaded.
    var root: IssueComment? {
        comments.first { $0.id == id }
    }

    /// Every comment except the top-level one, oldest first.
    var replies: [IssueComment] {
        comments.filter { $0.id != id }
    }

    /// Linear resolves a whole thread through its top-level comment.
    var isResolved: Bool {
        root?.isResolved ?? false
    }

    func contains(commentID: String) -> Bool {
        id == commentID || comments.contains { $0.id == commentID }
    }
}
