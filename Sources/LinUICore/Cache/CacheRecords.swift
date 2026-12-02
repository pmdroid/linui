import Foundation

// On-disk encoding for the offline cache. Inbox rows, issues and comments
// are stored as the JSON of the in-memory models (`InboxItem`,
// `IssueDetail`, `IssueComment`), so a new model field is cached without
// extra mapping code. A row that no longer decodes, for example after a
// field changed type, makes `WorkspaceCacheSync.restore()` wipe the cache
// and start empty. Bump `WorkspaceCacheFormat.version` for a change that
// would decode but mean something else; the store then drops old rows.

public enum WorkspaceCacheFormat {
    public static let version = 1

    public static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(value)
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(type, from: data)
    }
}

public extension IssueDetail {
    /// The issue without its comments (an IssueSnapshot in the plan's data
    /// model). The store keeps comments as separate rows (CommentNode).
    var snapshotWithoutComments: IssueDetail {
        var copy = self
        copy.comments = []
        return copy
    }

    /// The issue with `comments` attached in the given order. The store keeps
    /// each comment's position so the order Linear sent survives a relaunch.
    func attaching(_ comments: [IssueComment]) -> IssueDetail {
        var copy = self
        copy.comments = comments
        return copy
    }
}

/// One sidebar bucket as it was at the last sync.
public struct BucketRecord: Codable, Equatable, Sendable {
    /// Stable key for `InboxBucketID`: `all`, `project:<id>`, `noProject`,
    /// `reviews`, `other` or `muted`.
    public var key: String
    public var name: String
    /// Sidebar order, 0 for All.
    public var position: Int
    public var itemIDs: [String]
    public var unreadCount: Int

    public init(key: String, name: String, position: Int, itemIDs: [String], unreadCount: Int) {
        self.key = key
        self.name = name
        self.position = position
        self.itemIDs = itemIDs
        self.unreadCount = unreadCount
    }

    public init(_ bucket: InboxBucket, position: Int) {
        self.init(
            key: Self.key(for: bucket.id),
            name: bucket.name,
            position: position,
            itemIDs: bucket.items.map(\.id),
            unreadCount: bucket.unreadCount
        )
    }

    public var bucketID: InboxBucketID? {
        Self.bucketID(forKey: key)
    }

    public static func key(for id: InboxBucketID) -> String {
        switch id {
        case .home:
            "home"
        case .all:
            "all"
        case let .project(projectID):
            "project:\(projectID)"
        case .noProject:
            "noProject"
        case .reviews:
            "reviews"
        case .other:
            "other"
        case .muted:
            "muted"
        }
    }

    public static func bucketID(forKey key: String) -> InboxBucketID? {
        switch key {
        case "home":
            return .home
        case "all":
            return .all
        case "noProject":
            return .noProject
        case "reviews":
            return .reviews
        case "other":
            return .other
        case "muted":
            return .muted
        default:
            let prefix = "project:"
            guard key.hasPrefix(prefix), key.count > prefix.count else {
                return nil
            }
            return .project(String(key.dropFirst(prefix.count)))
        }
    }

    /// The buckets the sidebar shows for `items`, in sidebar order.
    public static func buckets(for items: [InboxItem]) -> [BucketRecord] {
        let outline = InboxOrganizer.outline(for: items)
        let ordered = [outline.all] + outline.projects
            + [outline.noProject, outline.reviews, outline.other].compactMap(\.self)
        return ordered.enumerated().map { BucketRecord($1, position: $0) }
    }
}
