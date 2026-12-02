import Foundation

/// Groups inbox rows the way the sidebar shows them.
///
/// Issue rows go to their project, or to No project when the issue has none.
/// Project rows go to that project. Pull-request rows go to Reviews.
/// Document, initiative, system, and unknown rows go to Other.
/// Empty buckets are omitted. All is always present, and so is Muted.
///
/// `muted` rows (hidden by a mute rule) go to Muted only: they are not in
/// All, a project, No project, Reviews or Other, so none of those unread
/// badges count them.
///
/// `silenced` rows (a `.silence` rule, as in a muted project) stay in their
/// buckets, but each bucket's `silencedIDs` names them, so no unread badge
/// counts them.
public enum InboxOrganizer {
    public static func outline(
        for items: [InboxItem],
        muted: [InboxItem] = [],
        silenced: Set<String> = []
    ) -> InboxOutline {
        let outline = outline(for: items, muted: muted)
        guard !silenced.isEmpty else {
            return outline
        }
        return outline.silencing(silenced)
    }

    private static func outline(for items: [InboxItem], muted: [InboxItem]) -> InboxOutline {
        let mutedIDs = Set(muted.map(\.id))
        let sorted = newestFirst(mutedIDs.isEmpty ? items : items.filter { !mutedIDs.contains($0.id) })

        var groups: [String: ProjectGroup] = [:]
        var noProject: [InboxItem] = []
        var reviews: [InboxItem] = []
        var other: [InboxItem] = []

        for item in sorted {
            switch destination(of: item) {
            case let .project(id, name):
                groups[id, default: ProjectGroup(id: id)].add(item, name: name)
            case .noProject:
                noProject.append(item)
            case .reviews:
                reviews.append(item)
            case .other:
                other.append(item)
            }
        }

        let projects = groups.values.map(\.bucket).sorted { lhs, rhs in
            let left = lhs.latestActivity ?? .distantPast
            let right = rhs.latestActivity ?? .distantPast
            if left != right {
                return left > right
            }
            if lhs.name != rhs.name {
                return lhs.name < rhs.name
            }
            return lhs.id.sortKey < rhs.id.sortKey
        }

        return InboxOutline(
            all: InboxBucket(id: .all, name: "All", items: sorted),
            projects: projects,
            noProject: bucket(.noProject, name: "No project", items: noProject),
            reviews: bucket(.reviews, name: "Reviews", items: reviews),
            other: bucket(.other, name: "Other", items: other),
            muted: InboxBucket(id: .muted, name: "Muted", items: newestFirst(muted))
        )
    }

    private static func newestFirst(_ items: [InboxItem]) -> [InboxItem] {
        items.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id < rhs.id
        }
    }

    private enum Destination {
        case project(id: String, name: String)
        case noProject
        case reviews
        case other
    }

    private static func destination(of item: InboxItem) -> Destination {
        switch item.category {
        case .pullRequest:
            .reviews
        case .document, .initiative, .system, .unknown:
            .other
        case .issue:
            projectDestination(id: item.projectID, name: item.projectName, missing: .noProject)
        case .project:
            projectDestination(id: item.projectID, name: item.projectName, missing: .other)
        }
    }

    private static func projectDestination(
        id: String?,
        name: String?,
        missing: Destination
    ) -> Destination {
        guard let id, !id.isEmpty else {
            return missing
        }
        let resolved = name?.isEmpty == false ? name ?? "Project" : "Project"
        return .project(id: id, name: resolved)
    }

    private static func bucket(_ id: InboxBucketID, name: String, items: [InboxItem]) -> InboxBucket? {
        items.isEmpty ? nil : InboxBucket(id: id, name: name, items: items)
    }
}

/// Rows of one project, newest first, plus the name, color, and icon to show.
private struct ProjectGroup {
    var id: String
    var name: String?
    var color: String?
    var icon: String?
    var items: [InboxItem] = []

    init(id: String) {
        self.id = id
    }

    /// Rows arrive newest first, so the first real value wins: a rename or a
    /// new color shows as soon as the newest row carries it.
    mutating func add(_ item: InboxItem, name rowName: String) {
        items.append(item)
        if name == nil || name == "Project" {
            name = rowName
        }
        if color == nil, let value = item.projectColor, !value.isEmpty {
            color = value
        }
        if icon == nil, let value = item.projectIcon, !value.isEmpty {
            icon = value
        }
    }

    var bucket: InboxBucket {
        InboxBucket(
            id: .project(id),
            name: name ?? "Project",
            items: items,
            glyph: ProjectGlyph(icon: icon, color: color)
        )
    }
}

private extension InboxOutline {
    func silencing(_ ids: Set<String>) -> InboxOutline {
        var copy = self
        copy.all = all.silencing(ids)
        copy.projects = projects.map { $0.silencing(ids) }
        copy.noProject = noProject?.silencing(ids)
        copy.reviews = reviews?.silencing(ids)
        copy.other = other?.silencing(ids)
        return copy
    }
}

private extension InboxBucket {
    func silencing(_ ids: Set<String>) -> InboxBucket {
        var copy = self
        copy.silencedIDs = Set(items.lazy.map(\.id).filter { ids.contains($0) })
        return copy
    }
}

private extension InboxBucketID {
    var sortKey: String {
        switch self {
        case let .project(id):
            id
        case .home, .all, .noProject, .reviews, .other, .muted:
            ""
        }
    }
}
