import LinUICore
import SwiftUI

/// All, then one inbox per project (newest activity first), No project,
/// Reviews, Muted, and Other. Buckets without rows are not in the outline, so
/// they do not appear, except Reviews, which lists GitHub pull requests, and
/// Muted, which lists what the rules hide. Both are always there.
///
/// Right-clicking a project mutes or hides it. A muted project stays,
/// dimmed with a bell-slash; a hidden one moves to the collapsed Hidden
/// section at the bottom, which can restore it.
struct SidebarView: View {
    /// The workspace in the header and the person in the footer.
    var identity: SidebarIdentity
    var outline: InboxOutline
    var status: SyncStatus
    /// Unread pull requests waiting for my review on GitHub.
    var reviewsUnreadCount: Int
    /// Rows the mute rules hide, Linear and GitHub together. Muted shows
    /// this count instead of an unread count.
    var mutedCount: Int
    /// The last failed inbox action, until the user dismisses it. It stays
    /// here after the error banner hides itself.
    var lastFailure: InboxActionFailure?
    var onRefresh: @MainActor () -> Void
    /// Shows `lastFailure` in the error banner again.
    var onShowFailure: @MainActor () -> Void
    /// Project mute and hide. Nil (previews) leaves the project menu off.
    var projectControls: SidebarProjectControls?
    @Binding var bucketID: InboxBucketID
    @Environment(\.openLinUISettings) private var openSettings

    var body: some View {
        VStack(spacing: 0) {
            workspaceHeader
            List(selection: bucketSelection) {
                row(outline.all, symbol: "tray.full")
                if !outline.projects.isEmpty || outline.noProject != nil {
                    sectionHeader("Projects")
                }
                ForEach(shownProjects) { bucket in
                    projectRow(bucket)
                }
                if let noProject = outline.noProject {
                    row(noProject, symbol: "tray")
                }
                sectionHeader("More")
                // Reviews come from GitHub, so the row counts GitHub pull
                // requests rather than Linear notifications.
                row(
                    InboxBucket(id: .reviews, name: "Reviews", items: []),
                    symbol: "eye",
                    unreadCount: reviewsUnreadCount
                )
                mutedRow
                if let other = outline.other {
                    row(other, symbol: "ellipsis.circle")
                }
                if let projectControls, !projectControls.state.hidden.isEmpty {
                    SidebarHiddenSection(controls: projectControls)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            footer
        }
        .background(LinUITheme.sidebar)
        .navigationSplitViewColumnWidth(min: 210, ideal: 236, max: 300)
        .compactNavigationTitle("Inboxes")
    }

    /// Projects with rows, less hidden ones. A hidden project's rows are in
    /// Muted, but one shown anyway would otherwise bring its row back.
    private var shownProjects: [InboxBucket] {
        guard let hidden = projectControls?.state.hiddenIDs, !hidden.isEmpty else {
            return outline.projects
        }
        return outline.projects.filter { bucket in
            guard case let .project(id) = bucket.id else {
                return true
            }
            return !hidden.contains(id)
        }
    }

    @ViewBuilder
    private func projectRow(_ bucket: InboxBucket) -> some View {
        let glyph = bucket.glyph ?? .swatch(colorHex: nil)
        if let projectControls, let project = SidebarProjectControls.reference(for: bucket) {
            let muted = projectControls.state.isMuted(project.id)
            row(bucket, glyph: glyph, isMuted: muted)
                .help(muted ? projectControls.muteHelp(project.id) : "")
                .contextMenu {
                    SidebarProjectMenu(project: project, controls: projectControls)
                }
        } else {
            row(bucket, glyph: glyph)
        }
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

    /// The workspace name, and the menu that switches workspaces.
    private var workspaceHeader: some View {
        WorkspaceHeader(identity: identity)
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
            if let lastFailure {
                Button {
                    onShowFailure()
                } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.orange)
                .help(lastFailure.message)
                .accessibilityLabel("Last inbox action failed: \(lastFailure.message)")
            }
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
            if let openSettings {
                Button {
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Settings")
            }
            if let viewer = identity.viewer {
                AvatarView(person: viewer, size: 22)
                    .help(viewer.displayName)
            }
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

    private var mutedRow: some View {
        HStack(spacing: 8) {
            marker(symbol: "bell.slash", glyph: nil)
                .frame(width: 14)
            Text("Muted")
                .lineLimit(1)
            Spacer(minLength: 4)
            if mutedCount > 0 {
                Text("\(mutedCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
        .tag(InboxBucketID.muted)
        .accessibilityLabel(mutedCount == 1 ? "Muted, 1 item" : "Muted, \(mutedCount) items")
        .help("Notifications and review requests your mute rules hide")
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 8)
            .selectionDisabled()
    }

    private func row(
        _ bucket: InboxBucket,
        symbol: String? = nil,
        glyph: ProjectGlyph? = nil,
        unreadCount: Int? = nil,
        isMuted: Bool = false
    ) -> some View {
        let unread: Int = unreadCount ?? bucket.unreadCount
        let label: String = isMuted ? "\(bucket.name), muted" : "\(bucket.name), \(unread) unread"
        return HStack(spacing: 8) {
            marker(symbol: symbol, glyph: glyph)
                .frame(width: 14)
                .opacity(isMuted ? 0.5 : 1)
            Text(bucket.name)
                .lineLimit(1)
                .opacity(isMuted ? 0.55 : 1)
            Spacer(minLength: 4)
            if isMuted {
                Image(systemName: "bell.slash")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else if unread > 0 {
                Text("\(unread)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(LinUITheme.tagFill))
            }
        }
        .tag(bucket.id)
        .accessibilityLabel(label)
    }

    /// A project's emoji icon is drawn as text. Linear's named icons are not
    /// bundled, so those projects get a dot in the project color.
    @ViewBuilder
    private func marker(symbol: String?, glyph: ProjectGlyph?) -> some View {
        switch glyph {
        case let .emoji(emoji, _)?:
            Text(emoji)
                .font(.caption)
        case let .swatch(colorHex)?:
            Circle()
                .fill(colorHex.flatMap { Color(hex: $0) } ?? .gray)
                .frame(width: 8, height: 8)
        case nil:
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
