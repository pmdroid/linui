import Foundation

/// Where the user clicked to comment on a diff line: the single column of
/// the unified view, or one half of the split view.
public enum DiffColumn: String, Equatable, Hashable, Sendable {
    case unified
    /// The base version, on the left of the split view.
    case left
    /// The head version, on the right of the split view.
    case right
}

public extension PatchLine {
    /// The line and side a new review comment on this line points at.
    ///
    /// The unified view follows GitHub's: an added or context line comments
    /// on the head version (`RIGHT`), a deleted line on the base version
    /// (`LEFT`). In the split view the half decides: a context line appears on
    /// both halves, so its left half comments on the base line number and its
    /// right half on the head line number. Nil for a half the line is not on.
    func commentAnchor(in column: DiffColumn) -> PatchAnchor? {
        switch column {
        case .unified:
            switch kind {
            case .addition, .context:
                newLine.map { PatchAnchor(side: .right, line: $0) }
            case .deletion:
                oldLine.map { PatchAnchor(side: .left, line: $0) }
            }
        case .left:
            kind == .addition ? nil : oldLine.map { PatchAnchor(side: .left, line: $0) }
        case .right:
            kind == .deletion ? nil : newLine.map { PatchAnchor(side: .right, line: $0) }
        }
    }
}

/// A new inline comment, pending until the review is submitted.
public struct DraftReviewComment: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var path: String
    public var line: Int
    public var side: DiffSide
    public var body: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        path: String,
        anchor: PatchAnchor,
        body: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.path = path
        line = anchor.line
        side = anchor.side
        self.body = body
        self.createdAt = createdAt
    }

    public var anchor: PatchAnchor {
        PatchAnchor(side: side, line: line)
    }
}

/// A reply to an existing review thread, pending until the review is
/// submitted.
public struct DraftThreadReply: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// The ID of the thread's first comment. GitHub's replies endpoint takes
    /// it.
    public var threadID: Int
    /// The thread's file, shown when the thread is no longer in the diff.
    public var path: String
    public var body: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        threadID: Int,
        path: String,
        body: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.threadID = threadID
        self.path = path
        self.body = body
        self.createdAt = createdAt
    }
}

/// Everything the user has written for one pull request's next review.
public struct PullRequestReviewDraft: Codable, Equatable, Sendable {
    public var summary: String
    public var comments: [DraftReviewComment]
    public var replies: [DraftThreadReply]
    /// The submit button the review bar highlights, set by applying a review
    /// suggestion. Only highlights: any button still submits as itself.
    public var event: ReviewEvent?

    public init(
        summary: String = "",
        comments: [DraftReviewComment] = [],
        replies: [DraftThreadReply] = [],
        event: ReviewEvent? = nil
    ) {
        self.summary = summary
        self.comments = comments
        self.replies = replies
        self.event = event
    }

    /// True without a summary, comment or reply. A highlighted `event` alone
    /// doesn't count, and isn't saved.
    public var isEmpty: Bool {
        summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && comments.isEmpty && replies.isEmpty
    }

    /// Inline comments and replies waiting to be submitted.
    public var pendingCount: Int {
        comments.count + replies.count
    }

    public var trimmedSummary: String {
        summary.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Keeps review drafts in `UserDefaults`, one entry per pull request, so they
/// survive restarts until they are submitted or discarded.
///
/// Keys start with `account.`, so signing out of Linear deletes them with the
/// other account data.
public struct ReviewDraftStore {
    public static let keyPrefix = "account.github.reviewDrafts."

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved draft, or an empty one. An unreadable entry reads as empty
    /// rather than failing the pane.
    public func draft(for ref: PullRequestRef) -> PullRequestReviewDraft {
        guard let data = defaults.data(forKey: key(for: ref)) else {
            return PullRequestReviewDraft()
        }
        return (try? JSONDecoder().decode(PullRequestReviewDraft.self, from: data)) ??
            PullRequestReviewDraft()
    }

    public func save(_ draft: PullRequestReviewDraft, for ref: PullRequestRef) {
        guard !draft.isEmpty, let data = try? JSONEncoder().encode(draft) else {
            defaults.removeObject(forKey: key(for: ref))
            return
        }
        defaults.set(data, forKey: key(for: ref))
    }

    public func key(for ref: PullRequestRef) -> String {
        "\(Self.keyPrefix)\(ref.owner)/\(ref.repo)#\(ref.number)"
    }
}
