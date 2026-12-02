// The menu bar extra is macOS-only; iOS has no menu bar.
#if os(macOS)
    import LinUIAgent
    import LinUICore
    import SwiftUI

    /// The popover's body for a signed-in inbox: the newest unread rows, or
    /// "All caught up" with Open LinUI when none match the filter.
    ///
    /// A row marked read (here, in the main window or by Mark all read) or
    /// archived leaves with a short fade. While the pointer is over the list
    /// the rows stay where they are (`MenuBarFeed.rows`), so nothing moves
    /// under the cursor; they go once it leaves.
    struct MenuBarFeedList: View {
        /// `MenuBarFeed.latest` for the filter: unread rows only.
        var latest: [InboxItem]
        /// The controller's visible rows, so a row held under the pointer
        /// shows its current read state.
        var current: [InboxItem]
        var filter: MenuBarFilter
        var linkedIssues: [PullRequestKey: LinkedIssue]
        @AppStorage private var grouping: InboxGrouping
        /// The cached review suggestion's verdict per row (PAS-3082).
        var suggestions: [InboxItem.ID: ReviewSuggestionBadge]
        var onOpen: @MainActor (InboxItem.ID) -> Void
        var onOpenApp: @MainActor () -> Void
        /// The rows shown when the pointer came over the list; nil while it
        /// is elsewhere.
        @State private var pinned: [InboxItem]?

        /// How long a row takes to fade out, or in.
        static var fade: Animation {
            .easeOut(duration: 0.2)
        }

        init(
            latest: [InboxItem],
            current: [InboxItem],
            filter: MenuBarFilter,
            groupingKey: String = InboxGrouping.preferenceKey(workspaceID: LinearAccount.sample.workspaceID),
            linkedIssues: [PullRequestKey: LinkedIssue] = [:],
            suggestions: [InboxItem.ID: ReviewSuggestionBadge] = [:],
            onOpen: @escaping @MainActor (InboxItem.ID) -> Void,
            onOpenApp: @escaping @MainActor () -> Void
        ) {
            self.latest = latest
            self.current = current
            self.filter = filter
            self.linkedIssues = linkedIssues
            _grouping = AppStorage(wrappedValue: .none, groupingKey)
            self.suggestions = suggestions
            self.onOpen = onOpen
            self.onOpenApp = onOpenApp
        }

        var body: some View {
            let rows = MenuBarFeed.rows(latest: latest, pinned: pinned, current: current)
            Group {
                if rows.isEmpty {
                    MenuBarCaughtUp(filter: filter, onOpenApp: onOpenApp)
                        .transition(.opacity)
                } else {
                    feed(rows)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            pinned = inside ? rows : nil
                        }
                        .transition(.opacity)
                }
            }
            .animation(Self.fade, value: rows.map(\.id))
            .onChange(of: filter) { _, _ in
                pinned = nil
            }
            .onDisappear {
                pinned = nil
            }
        }

        @ViewBuilder
        private func feed(_ rows: [InboxItem]) -> some View {
            if grouping == .priority {
                let currentByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
                let sections = InboxGrouping.priority.sections(pinned ?? rows, linkedIssues: linkedIssues)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        InboxSectionLabel(key: section.id, count: section.rows.count)
                            .padding(.horizontal, 12)
                            .padding(.top, 4)
                            .accessibilityAddTraits(.isHeader)
                        MenuBarRowList(
                            items: section.rows.compactMap { currentByID[$0.id] },
                            suggestions: suggestions,
                            onOpen: onOpen
                        )
                    }
                }
            } else {
                MenuBarRowList(items: rows, suggestions: suggestions, onOpen: onOpen)
            }
        }
    }

    /// The empty state when no unread row matches the filter.
    struct MenuBarCaughtUp: View {
        var filter: MenuBarFilter
        var onOpenApp: @MainActor () -> Void

        var body: some View {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle")
                    .font(.title2)
                    .foregroundStyle(LinUITheme.secondaryText)
                Text(MenuBarFeed.caughtUpTitle)
                    .font(.subheadline.weight(.medium))
                Text(filter.caughtUpDetail)
                    .font(.caption)
                    .foregroundStyle(LinUITheme.secondaryText)
                Button("Open LinUI") {
                    onOpenApp()
                }
                .controlSize(.small)
                .padding(.top, 4)
                .help("Open the LinUI window")
            }
            .frame(maxWidth: .infinity, minHeight: 160)
        }
    }
#endif
