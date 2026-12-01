import Foundation

/// One comment thread as Linear's web app shows it: a top-level comment and
/// its replies, one level deep.
public struct CommentThread: Equatable, Sendable, Identifiable {
    /// The top-level comment's ID. New replies use it as `parentId`.
    public var id: String
    /// The top-level comment first (when it is loaded), then replies oldest first.
    public var comments: [IssueComment]

    public init(id: String, comments: [IssueComment]) {
        self.id = id
        self.comments = comments
    }
}

public enum CommentThreading {
    /// Groups an issue's comments into threads, oldest thread first.
    ///
    /// Linear nests replies one level deep, so a reply to a reply joins its
    /// top-level comment's thread. A reply whose parent was not loaded gets a
    /// thread keyed by that parent's ID, so replying to it still nests under
    /// the right comment. Duplicate IDs keep the first copy.
    public static func threads(_ comments: [IssueComment]) -> [CommentThread] {
        var byID: [String: IssueComment] = [:]
        var unique: [IssueComment] = []
        for comment in comments where byID[comment.id] == nil {
            byID[comment.id] = comment
            unique.append(comment)
        }

        var order: [String] = []
        var members: [String: [IssueComment]] = [:]
        for comment in unique.sorted(by: chronological) {
            let root = rootID(of: comment.id, in: byID)
            if members[root] == nil {
                order.append(root)
            }
            members[root, default: []].append(comment)
        }
        return order.map { root in
            let thread = members[root] ?? []
            let head = thread.filter { $0.id == root }
            return CommentThread(id: root, comments: head + thread.filter { $0.id != root })
        }
    }

    /// The top-level comment that `commentID` belongs to. Follows `parentID`
    /// through the loaded comments and stops at the first parent that is not
    /// loaded.
    public static func rootID(of commentID: String, in comments: [IssueComment]) -> String {
        var byID: [String: IssueComment] = [:]
        for comment in comments where byID[comment.id] == nil {
            byID[comment.id] = comment
        }
        return rootID(of: commentID, in: byID)
    }

    private static func rootID(of commentID: String, in byID: [String: IssueComment]) -> String {
        var current = commentID
        var seen: Set<String> = [current]
        while let parent = byID[current]?.parentID, !seen.contains(parent) {
            seen.insert(parent)
            current = parent
        }
        return current
    }

    private static func chronological(_ lhs: IssueComment, _ rhs: IssueComment) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt < rhs.createdAt
        }
        return lhs.id < rhs.id
    }
}
