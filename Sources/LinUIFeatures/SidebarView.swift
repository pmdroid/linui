import LinUICore
import SwiftUI

struct SidebarView: View {
    var outline: InboxOutline
    var projectColors: [String: String]
    var status: SyncStatus
    var onRefresh: @MainActor () -> Void
    @Binding var bucketID: InboxBucketID

    var body: some View {
        VStack(spacing: 0) {
            workspaceHeader
            List(selection: bucketSelection) {
                row(outline.all, symbol: "tray.full")
                sectionHeader("Projects")
                ForEach(outline.projects) { bucket in
                    row(bucket, dot: color(for: bucket))
                }
                if let noProject = outline.noProject {
                    row(noProject, symbol: "tray")
                }
                if outline.reviews != nil || outline.other != nil {
                    sectionHeader("More")
                }
                if let reviews = outline.reviews {
                    row(reviews, symbol: "eye")
                }
                if let other = outline.other {
                    row(other, symbol: "ellipsis.circle")
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            footer
        }
        .background(LinUITheme.sidebar)
        .navigationSplitViewColumnWidth(min: 210, ideal: 236, max: 300)
    }

    private var bucketSelection: Binding<InboxBucketID?> {
        Binding(
            get: { bucketID },
            set: { newValue in
                if let newValue {
                    bucketID = newValue
                }
            }
        )
    }

    private var workspaceHeader: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinUITheme.accent)
                .frame(width: 22, height: 22)
                .overlay {
                    Text(String(SampleWorkspace.name.prefix(1)))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
            Text(SampleWorkspace.name)
                .font(.headline)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            // Redraws every second so "Synced 12s ago" keeps counting.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(status.label(now: context.date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .help(statusHelp)
            Spacer()
            Button {
                onRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Refresh now")
            .accessibilityLabel("Refresh inbox")
            AvatarView(
                person: Person(id: "viewer", displayName: SampleWorkspace.viewerName, avatarURL: nil),
                size: 22
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var statusColor: Color {
        switch status.phase {
        case .rateLimited, .failed:
            Color.orange.opacity(0.9)
        case .syncing where status.lastSyncedAt == nil:
            Color.secondary
        case .idle, .syncing:
            Color.green.opacity(0.85)
        }
    }

    private var statusHelp: String {
        switch status.phase {
        case let .failed(message, _):
            message
        case .rateLimited:
            "Linear asked LinUI to slow down. Polling resumes after the wait."
        case .idle, .syncing:
            "Inbox is checked on the interval set in Settings."
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 8)
            .selectionDisabled()
    }

    private func row(_ bucket: InboxBucket, symbol: String? = nil, dot: Color? = nil) -> some View {
        HStack(spacing: 8) {
            marker(symbol: symbol, dot: dot)
            Text(bucket.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            if bucket.unreadCount > 0 {
                Text("\(bucket.unreadCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
            }
        }
        .tag(bucket.id)
        .accessibilityLabel("\(bucket.name), \(bucket.unreadCount) unread")
    }

    @ViewBuilder
    private func marker(symbol: String?, dot: Color?) -> some View {
        if let dot {
            Circle()
                .fill(dot)
                .frame(width: 8, height: 8)
        } else if let symbol {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 14)
        }
    }

    private func color(for bucket: InboxBucket) -> Color {
        guard case let .project(id) = bucket.id, let hex = projectColors[id] else {
            return .gray
        }
        return Color(hex: hex) ?? .gray
    }
}
