import LinUICore
import SwiftUI

struct InboxGroupingPicker: View {
    @Binding var grouping: InboxGrouping

    var body: some View {
        Menu {
            Picker("Group by", selection: $grouping) {
                ForEach(InboxGrouping.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            Text("Group by")
        }
        .controlSize(.small)
        .help("Group by: \(grouping.title)")
        .accessibilityValue(grouping.title)
        .fixedSize()
    }
}

struct InboxFilterPicker: View {
    @Binding var filter: InboxFilter

    var body: some View {
        Picker("Filter", selection: $filter) {
            ForEach(InboxFilter.allCases, id: \.self) { option in
                Text(option.title).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 116)
    }
}

struct InboxSectionLabel: View {
    var key: InboxSectionKey
    var count: Int
    var project: InboxBucket?

    var body: some View {
        HStack(spacing: 6) {
            marker
                .accessibilityHidden(true)
            Text(project?.name ?? key.title)
                .lineLimit(1)
            Text(count.formatted())
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.semibold))
    }

    @ViewBuilder
    private var marker: some View {
        switch key {
        case let .issuePriority(priority):
            PriorityIcon(priority: priority)
        case .pullRequests, .type(.reviews):
            Image(systemName: "arrow.triangle.pull")
        case .project:
            SidebarProjectMarker(symbol: "tray", glyph: project?.glyph)
        case let .type(category):
            Image(systemName: symbol(for: category))
        case .flat:
            EmptyView()
        }
    }

    private func symbol(for category: AlertCategory) -> String {
        switch category {
        case .mentions: "at"
        case .assignments: "person"
        case .reviews: "arrow.triangle.pull"
        case .comments: "bubble"
        case .statusChanges: "circle.dotted"
        case .other: "ellipsis.circle"
        }
    }
}

struct InboxSectionHeader: View {
    var key: InboxSectionKey
    var count: Int
    var project: InboxBucket?
    @Binding var expanded: Bool
    var markRead: (() -> Void)?

    var body: some View {
        HStack {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    InboxSectionLabel(key: key, count: count, project: project)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if let markRead {
                Button("Mark read", action: markRead)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(LinUITheme.accent)
                    .accessibilityLabel("Mark \(project?.name ?? key.title) as read")
            }
        }
        .textCase(nil)
    }
}

@MainActor
struct InboxSectionPresentation {
    var projects: [InboxBucket] = []
    var expansion: (InboxSectionKey) -> Binding<Bool> = { _ in .constant(true) }

    func header(_ section: InboxSection<some Any>, markRead: (() -> Void)?) -> some View {
        let project = projects.first { bucket in
            guard case let .project(id) = bucket.id else {
                return false
            }
            return section.id == .project(id)
        }
        return InboxSectionHeader(
            key: section.id,
            count: section.rows.count,
            project: project,
            expanded: expansion(section.id),
            markRead: markRead
        )
    }
}
