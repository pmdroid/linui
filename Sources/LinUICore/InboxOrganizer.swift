import Foundation

/// Groups inbox rows the way the sidebar shows them.
///
/// Issue rows go to their project, or to No project when the issue has none.
/// Project rows go to that project. Pull-request rows go to Reviews.
/// Document, initiative, system, and unknown rows go to Other.
/// Empty buckets are omitted. All is always present.
public enum InboxOrganizer {
    public static func outline(for items: [InboxItem]) -> InboxOutline {
        let sorted = items.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id < rhs.id
        }

        var projectItems: [String: [InboxItem]] = [:]
        var projectNames: [String: String] = [:]
        var noProject: [InboxItem] = []
        var reviews: [InboxItem] = []
        var other: [InboxItem] = []

        for item in sorted {
            switch destination(of: item) {
            case let .project(id, name):
                projectItems[id, default: []].append(item)
                projectNames[id] = name
            case .noProject:
                noProject.append(item)
            case .reviews:
                reviews.append(item)
            case .other:
                other.append(item)
            }
        }

        let projects = projectItems.map { id, grouped in
            InboxBucket(id: .project(id), name: projectNames[id] ?? "Project", items: grouped)
        }
        .sorted { lhs, rhs in
            let left = lhs.items.map(\.createdAt).max() ?? .distantPast
            let right = rhs.items.map(\.createdAt).max() ?? .distantPast
            if left != right {
                return left > right
            }
            return lhs.name < rhs.name
        }

        return InboxOutline(
            all: InboxBucket(id: .all, name: "All", items: sorted),
            projects: projects,
            noProject: bucket(.noProject, name: "No project", items: noProject),
            reviews: bucket(.reviews, name: "Reviews", items: reviews),
            other: bucket(.other, name: "Other", items: other)
        )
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
