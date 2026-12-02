import GitHubAPI
import LinUICore
import SwiftUI

/// The Reviews bucket: open pull requests from GitHub in two tabs, each row
/// with its linked Linear issue when there is one.
struct ReviewsListView: View {
    var queue: ReviewQueue
    /// Nil for the sample queue, which is never polled.
    var status: ReviewSyncStatus?
    @Binding var tab: ReviewTab
    @Binding var rowID: ReviewRow.ID?
    @Binding var grouping: InboxGrouping
    @Binding var filter: InboxFilter
    var presentation: InboxSectionPresentation
    var onMarkRead: ([ReviewRow]) -> Void
    var onOpen: (ReviewRow.ID) -> Void
    @State private var picks = InboxMultiSelection()
    /// GitHub sign-in, for the connect prompt. Absent in previews.
    @Environment(GitHubConnection.self) private var github: GitHubConnection?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(LinUITheme.hairline)
            content
        }
        .background(LinUITheme.list)
        .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 460)
    }

    private var rows: [ReviewRow] {
        queue.rows(for: tab).filter { filter == .all || $0.isUnread }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Reviews")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                statusLine
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Picker("Reviews", selection: $tab) {
                ForEach(ReviewTab.allCases) { tab in
                    Text("\(tab.title) \(queue.rows(for: tab).count)").tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack {
                Spacer()
                MarkAllReadButton(unread: rows.filter(\.isUnread).count) {
                    onMarkRead(rows.filter(\.isUnread))
                }
                InboxFilterPicker(filter: $filter)
                InboxGroupingPicker(grouping: $grouping)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch status ?? .idle {
        case .idle, .upToDate:
            Text("\(queue.unreadCount) unread")
        case .loading:
            Text("Loading from GitHub…")
        case .notConnected:
            Text("GitHub not connected")
        case let .rateLimited(until):
            Text("GitHub rate limit, retry \(until, style: .relative)")
        case let .failed(message):
            Text(message)
        }
    }

    private var emptyTitle: String {
        tab == .reviewRequested ? "No reviews waiting" : "No open pull requests"
    }

    private var emptyDetail: String {
        tab == .reviewRequested ? "Nobody is waiting on your review." : "You have no open pull requests."
    }

    private var sections: [InboxSection<ReviewRow>] {
        grouping.sections(
            rows,
            key: { grouping.key(for: $0) },
            unread: \.isUnread,
            date: \.pullRequest.updatedAt
        )
    }

    private var selection: Binding<Set<ReviewRow.ID>> {
        let order = sections.filter { presentation.expansion($0.id).wrappedValue }
            .flatMap(\.rows).map(\.id)
        return Binding {
            picks.ids(open: rowID).intersection(order)
        } set: { ids in
            let previous = rowID
            let open = picks.update(to: ids, open: previous, order: order)
            rowID = open
            if let open, open != previous, ids.count == 1 {
                Task { onOpen(open) }
            }
        }
    }

    private func reviewRow(_ row: ReviewRow) -> some View {
        ReviewRowView(row: row)
            .tag(row.id)
    }

    @ViewBuilder
    private var content: some View {
        if status == .notConnected {
            if let github {
                GitHubConnectView(connection: github)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Connect GitHub",
                    systemImage: "arrow.triangle.pull",
                    description: Text(
                        "Reviews come from GitHub. Connect an account to list the pull requests that wait for you."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if rows.isEmpty {
            ContentUnavailableView(
                filter == .unread ? "All caught up" : emptyTitle,
                systemImage: "checkmark.circle",
                description: Text(filter == .unread ? "No unread pull requests here." : emptyDetail)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: selection) {
                if grouping == .none {
                    ForEach(rows, content: reviewRow)
                } else {
                    ForEach(sections) { section in
                        Section {
                            if presentation.expansion(section.id).wrappedValue {
                                ForEach(section.rows, content: reviewRow)
                            }
                        } header: {
                            let unread = section.rows.filter(\.isUnread)
                            presentation.header(
                                section,
                                markRead: unread.isEmpty ? nil : { onMarkRead(unread) }
                            )
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}

/// One pull request: unread dot, author, repository and number, title, and
/// the linked Linear issue. The Reviews and Muted lists both show it.
struct ReviewRowView: View {
    var row: ReviewRow

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(row.isUnread ? LinUITheme.unread : Color.clear)
                .frame(width: 7, height: 7)
                .padding(.top, 6)
                .accessibilityLabel(row.isUnread ? "Unread" : "Read")
            AvatarView(person: row.pullRequest.author, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(row.pullRequest.key.description)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if row.pullRequest.isDraft {
                        Text("Draft")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(LinUITheme.tagFill))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(RelativeTime.string(from: row.pullRequest.updatedAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(row.pullRequest.title)
                    .font(.subheadline)
                    .lineLimit(2)
                issueLine
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var issueLine: some View {
        if let issue = row.primaryIssue {
            HStack(spacing: 6) {
                Text(issue.identifier)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LinUITheme.accent)
                Text(issue.projectName ?? issue.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if row.linkedIssues.count > 1 {
                    Text("+\(row.linkedIssues.count - 1)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text("No linked issue")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}
