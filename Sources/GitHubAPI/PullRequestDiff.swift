import Crypto
import Foundation

/// A review comment and its replies.
public struct ReviewThread: Equatable, Sendable, Identifiable {
    /// The first comment's ID.
    public var id: Int
    public var comments: [ReviewComment]

    public init(comments: [ReviewComment]) {
        precondition(!comments.isEmpty, "A thread has at least one comment.")
        id = comments[0].id
        self.comments = comments
    }

    public var root: ReviewComment {
        comments[0]
    }

    public var path: String {
        root.path
    }

    /// The thread's line in the current diff. Replies inherit the first
    /// comment's position.
    public var anchor: PatchAnchor? {
        root.anchor
    }

    /// The code the thread was written on is no longer in the diff.
    public var isOutdated: Bool {
        !root.isFileLevel && root.line == nil
    }
}

public enum ReviewThreading {
    /// Groups comments into threads. GitHub points each reply's
    /// `in_reply_to_id` at the thread's first comment; a chain is followed
    /// anyway, and a reply whose parent is missing starts its own thread.
    public static func threads(_ comments: [ReviewComment]) -> [ReviewThread] {
        let byID = Dictionary(comments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var grouped: [Int: [ReviewComment]] = [:]
        for comment in comments {
            grouped[rootID(of: comment, in: byID), default: []].append(comment)
        }
        return grouped.values
            .map { ReviewThread(comments: $0.sorted(by: chronological)) }
            .sorted { chronological($0.root, $1.root) }
    }

    private static func rootID(of comment: ReviewComment, in byID: [Int: ReviewComment]) -> Int {
        var current = comment
        var seen: Set<Int> = [comment.id]
        while let parentID = current.inReplyToID, let parent = byID[parentID],
              seen.insert(parentID).inserted
        {
            current = parent
        }
        return current.id
    }

    private static func chronological(_ lhs: ReviewComment, _ rhs: ReviewComment) -> Bool {
        (lhs.createdAt, lhs.id) < (rhs.createdAt, rhs.id)
    }
}

public enum DiffLayout: String, CaseIterable, Identifiable, Sendable {
    case unified
    case split

    public var id: Self {
        self
    }

    public var label: String {
        rawValue.capitalized
    }
}

/// One row of a rendered file diff. The pane renders rows lazily, so a long
/// file costs only the rows on screen.
public struct PatchRow: Equatable, Sendable, Identifiable {
    public enum Content: Equatable, Sendable {
        case hunk(String)
        /// A unified-view line.
        case line(PatchLine)
        /// A split-view row: the base line on the left, the head line on the
        /// right. A context line appears on both sides.
        case pair(left: PatchLine?, right: PatchLine?)
        case thread(ReviewThread)
        /// A pending inline comment, under the line it is on.
        case draft(DraftReviewComment)
        /// The editor for a new comment on this line and side.
        case composer(PatchAnchor)
    }

    public var id: String
    public var content: Content

    public init(id: String, content: Content) {
        self.id = id
        self.content = content
    }
}

/// One changed file, parsed and with its review threads placed.
public struct PullRequestFileDiff: Equatable, Sendable, Identifiable {
    public var file: PullRequestFile
    public var content: FilePatchContent
    public var unifiedRows: [PatchRow]
    public var splitRows: [PatchRow]
    /// Threads shown inline, under their line.
    public var lineThreadCount: Int
    /// Threads on the whole file, or on a line the patch doesn't show.
    public var fileThreads: [ReviewThread]
    /// Threads on code that changed since they were written.
    public var outdatedThreads: [ReviewThread]
    /// The patch line each commentable line and side is on.
    var lineIDs: [PatchAnchor: Int]

    public var id: String {
        file.filename
    }

    public func rows(for layout: DiffLayout) -> [PatchRow] {
        layout == .split ? splitRows : unifiedRows
    }

    public var threadCount: Int {
        lineThreadCount + fileThreads.count + outdatedThreads.count
    }

    /// Identifies this version of the file for the local "viewed" mark.
    public var viewedKey: String

    public init(file: PullRequestFile, threads: [ReviewThread]) {
        self.file = file
        let source = file.patch ?? file.sha ?? file.status
        let hash = SHA256.hash(data: Data(source.utf8)).description
        viewedKey = "\(file.filename)@\(hash)"
        content = PatchParser.content(for: file)
        let hunks = content.hunks
        var lineIDs: [PatchAnchor: Int] = [:]
        // Walk backwards so the first patch line wins when hunk ranges overlap.
        for hunk in hunks.reversed() {
            for line in hunk.lines.reversed() {
                if let old = line.oldLine {
                    lineIDs[PatchAnchor(side: .left, line: old)] = line.id
                }
                if let new = line.newLine {
                    lineIDs[PatchAnchor(side: .right, line: new)] = line.id
                }
            }
        }
        var byLine: [Int: [ReviewThread]] = [:]
        var fileThreads: [ReviewThread] = []
        var outdated: [ReviewThread] = []
        for thread in threads {
            if let anchor = thread.anchor, let lineID = lineIDs[anchor] {
                byLine[lineID, default: []].append(thread)
            } else if thread.isOutdated {
                outdated.append(thread)
            } else {
                fileThreads.append(thread)
            }
        }
        self.lineIDs = lineIDs
        lineThreadCount = byLine.values.reduce(0) { $0 + $1.count }
        self.fileThreads = fileThreads
        outdatedThreads = outdated
        unifiedRows = Self.unifiedRows(hunks, threads: byLine)
        splitRows = Self.splitRows(hunks, threads: byLine)
    }

    static func unifiedRows(_ hunks: [PatchHunk], threads: [Int: [ReviewThread]]) -> [PatchRow] {
        var rows: [PatchRow] = []
        for hunk in hunks {
            rows.append(PatchRow(id: "h\(hunk.id)", content: .hunk(hunk.header)))
            for line in hunk.lines {
                rows.append(PatchRow(id: "l\(line.id)", content: .line(line)))
                appendThreads(threads[line.id], to: &rows)
            }
        }
        return rows
    }

    /// Pairs each run of deletions with the additions that follow it, line by
    /// line, the way side-by-side diffs line up a changed block.
    static func splitRows(_ hunks: [PatchHunk], threads: [Int: [ReviewThread]]) -> [PatchRow] {
        var rows: [PatchRow] = []
        for hunk in hunks {
            rows.append(PatchRow(id: "h\(hunk.id)", content: .hunk(hunk.header)))
            var deletions: [PatchLine] = []
            var additions: [PatchLine] = []
            func flush() {
                for index in 0 ..< max(deletions.count, additions.count) {
                    let left = index < deletions.count ? deletions[index] : nil
                    let right = index < additions.count ? additions[index] : nil
                    appendPair(left: left, right: right, threads: threads, to: &rows)
                }
                deletions.removeAll(keepingCapacity: true)
                additions.removeAll(keepingCapacity: true)
            }
            for line in hunk.lines {
                switch line.kind {
                case .deletion:
                    if !additions.isEmpty {
                        flush()
                    }
                    deletions.append(line)
                case .addition:
                    additions.append(line)
                case .context:
                    flush()
                    appendPair(left: line, right: line, threads: threads, to: &rows)
                }
            }
            flush()
        }
        return rows
    }

    private static func appendPair(
        left: PatchLine?,
        right: PatchLine?,
        threads: [Int: [ReviewThread]],
        to rows: inout [PatchRow]
    ) {
        rows.append(PatchRow(
            id: "p\(left?.id ?? -1):\(right?.id ?? -1)",
            content: .pair(left: left, right: right)
        ))
        appendThreads(left.flatMap { threads[$0.id] }, to: &rows)
        if right?.id != left?.id {
            appendThreads(right.flatMap { threads[$0.id] }, to: &rows)
        }
    }

    private static func appendThreads(_ threads: [ReviewThread]?, to rows: inout [PatchRow]) {
        for thread in threads ?? [] {
            rows.append(PatchRow(id: "t\(thread.id)", content: .thread(thread)))
        }
    }
}

/// A loaded pull request, ready for the diff pane.
public struct PullRequestDiff: Equatable, Sendable {
    public var ref: PullRequestRef
    public var metadata: PullRequestMetadata
    public var reviews: [PullRequestReview]
    public var files: [PullRequestFileDiff]
    /// Threads on files that are not in the list, for example past GitHub's
    /// 3,000-file cap.
    public var otherThreads: [ReviewThread]
    public var filesTruncated: Bool
    /// CI on the head commit, when GitHub returned check runs.
    public var checks: PullRequestChecks?

    public init(_ snapshot: PullRequestSnapshot) {
        ref = snapshot.ref
        metadata = snapshot.metadata
        checks = snapshot.checks
        reviews = snapshot.reviews
            .filter { $0.state != .pending }
            .sorted { ($0.submittedAt ?? .distantPast, $0.id) < ($1.submittedAt ?? .distantPast, $1.id) }
        filesTruncated = snapshot.filesTruncated
        var byPath = Dictionary(grouping: ReviewThreading.threads(snapshot.comments), by: \.path)
        files = snapshot.files.map { file in
            PullRequestFileDiff(file: file, threads: byPath.removeValue(forKey: file.filename) ?? [])
        }
        otherThreads = byPath.values.flatMap(\.self).sorted { ($0.root.createdAt, $0.id) < (
            $1.root.createdAt,
            $1.id
        ) }
    }

    public var additions: Int {
        files.reduce(0) { $0 + $1.file.additions }
    }

    public var deletions: Int {
        files.reduce(0) { $0 + $1.file.deletions }
    }
}
