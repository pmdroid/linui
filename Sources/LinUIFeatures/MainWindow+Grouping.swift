import LinUICore
import SwiftUI

extension MainWindow {
    /// The Reviews bucket lists GitHub pull requests, Muted lists what the
    /// rules hide, and every other bucket lists Linear notifications.
    @ViewBuilder
    func contentView(_ outline: InboxOutline) -> some View {
        if bucketID == .home {
            homeBoard
        } else if bucketID == .muted {
            mutedList
        } else if bucketID == .reviews {
            ReviewsListView(
                queue: reviewQueue,
                status: reviewSync?.status,
                tab: $reviewTab,
                rowID: $reviewRowID.showingSelection(.detail, in: $compactColumn),
                grouping: $grouping,
                filter: filterBinding,
                presentation: sectionPresentation,
                onMarkRead: markReviewsRead,
                onOpen: openReview
            )
        } else {
            InboxListView(
                bucket: outline.bucket(id: bucketID),
                items: grouping == .none ? visibleItems(in: bucketID) : filteredItems(in: bucketID),
                selection: selectionBinding,
                openID: itemID,
                filter: filterBinding,
                handlers: handlers,
                markAllCount: markAllReadTargets.count,
                onMarkAllRead: { markAllRead() },
                grouping: $grouping,
                sections: inboxSections(bucketID),
                presentation: sectionPresentation
            )
        }
    }

    var sectionPresentation: InboxSectionPresentation {
        InboxSectionPresentation(
            projects: grouping == .project ? projectSections : [],
            expansion: sectionExpansion
        )
    }

    private var projectSections: [InboxBucket] {
        let sidebar = controller.outline.projects
        var known = Set(sidebar.map(\.id))
        let allProjects = InboxOrganizer.outline(for: controller.items).projects
        let hidden = allProjects.filter { known.insert($0.id).inserted }
        let linked = linkedReviewIssues.values.sorted { $0.id < $1.id }.compactMap { issue -> InboxBucket? in
            guard let id = issue.projectID, !id.isEmpty, known.insert(.project(id)).inserted else {
                return nil
            }
            return InboxBucket(
                id: .project(id),
                name: issue.projectName ?? "Project",
                items: [],
                glyph: ProjectGlyph(icon: issue.projectIcon, color: issue.projectColor)
            )
        }
        return sidebar + hidden + linked
    }

    var linkedReviewIssues: [PullRequestKey: LinkedIssue] {
        if let reviewSync {
            return reviewSync.linkedIssuesByPullRequest
        }
        guard identity == .sample else {
            return [:]
        }
        let queue = SampleWorkspace.reviewQueue(seen: sampleReviewSeen)
        return queue.linkedIssuesByPullRequest
    }

    func inboxSections(_ bucket: InboxBucketID) -> [InboxSection<InboxItem>] {
        let rows = grouping == .none ? visibleItems(in: bucket) : filteredItems(in: bucket)
        return grouping.sections(rows, linkedIssues: linkedReviewIssues)
    }

    func listedItems(in bucket: InboxBucketID) -> [InboxItem] {
        inboxSections(bucket).filter { isSectionExpanded($0.id) }.flatMap(\.rows)
    }

    func filteredItems(in bucket: InboxBucketID) -> [InboxItem] {
        filters[bucket].apply(to: controller.outline.bucket(id: bucket)?.items ?? [])
    }

    var visibleMutedEntries: [MutedEntry] {
        mutedInbox.orderedEntries(mutedMode).filter { filters[.muted] == .all || $0.isUnread }
    }

    var mutedSections: [InboxSection<MutedEntry>] {
        let entries = visibleMutedEntries
        let links = linkedReviewIssues
        return grouping.sections(entries, key: { entry in
            switch entry.content {
            case let .notification(item):
                grouping.key(for: item, linkedIssue: item.linkedIssue(in: links))
            case let .review(row):
                grouping.key(for: row)
            }
        }, unread: \.isUnread, date: \.date)
    }

    func isSectionExpanded(_ key: InboxSectionKey) -> Bool {
        !collapsedSections.split(separator: "\n").contains { $0 == key.preferenceID }
    }

    func sectionExpansion(_ key: InboxSectionKey) -> Binding<Bool> {
        Binding {
            isSectionExpanded(key)
        } set: { expanded in
            var keys = Set(collapsedSections.split(separator: "\n").map(String.init))
            if expanded {
                keys.remove(key.preferenceID)
            } else {
                keys.insert(key.preferenceID)
            }
            collapsedSections = keys.sorted().joined(separator: "\n")
        }
    }
}
