#if os(macOS)
    import LinUICore
    import SwiftUI

    struct AgentSessionsOverview: View {
        var store: LinearAgentSessionsStore
        var openIssue: (LinearAgentSession) -> Void
        @State private var grouping = LinearAgentSessionGrouping.project
        @State private var selection: Filter? = .view(.all)
        @State private var query = ""

        private enum Filter: Hashable {
            case view(LinearAgentSessionView)
            case group(LinearAgentSessionGrouping.Key)

            func matches(_ session: LinearAgentSession, today: Date) -> Bool {
                switch self {
                case let .view(view): view.matches(session, today: today)
                case let .group(.project(id)): session.issue?.project?.id == id
                case let .group(.agent(id)): session.agent.id == id
                case let .group(.status(status)): session.issueStatus == status
                }
            }
        }

        private static let metrics: [LinearAgentSessionView] = [.running, .needsMe, .failed, .finishedToday]

        var body: some View {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let sessions = store.sessions
                let projects = LinearAgentSessionGrouping.project.groups(in: sessions)
                let agents = LinearAgentSessionGrouping.agent.groups(in: sessions)
                let counts = counts(in: sessions, today: context.date)
                let groups = visibleGroups(in: sessions, today: context.date)
                Group {
                    if let session = store.selectedSession {
                        HSplitView {
                            sessionList(groups: groups, now: context.date, compact: true)
                                .frame(minWidth: 200, idealWidth: 290, maxWidth: 380)
                            AgentSessionOverviewDetail(
                                store: store,
                                session: session,
                                now: context.date,
                                close: { store.select(nil) },
                                openIssue: { openIssue(session) }
                            )
                            .id(session.id)
                            .frame(minWidth: 616)
                        }
                    } else {
                        NavigationSplitView {
                            sidebar(counts: counts, projects: projects, agents: agents)
                                .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 260)
                        } detail: {
                            overview(counts: counts, groups: groups, now: context.date)
                        }
                        .navigationSplitViewStyle(.balanced)
                    }
                }
                .onChange(of: projects.map(\.id) + agents.map(\.id)) { _, keys in
                    if case let .group(key) = selection, !keys.contains(key) {
                        selection = .view(.all)
                    }
                }
            }
            .searchable(text: $query, placement: .toolbar, prompt: "Search sessions…")
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Picker("Group sessions", selection: $grouping) {
                        ForEach(LinearAgentSessionGrouping.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }

        private func counts(in sessions: [LinearAgentSession], today: Date) -> [LinearAgentSessionView: Int] {
            Dictionary(uniqueKeysWithValues: LinearAgentSessionView.allCases.map { view in
                (view, sessions.count { view.matches($0, today: today) })
            })
        }

        private func visibleGroups(
            in sessions: [LinearAgentSession],
            today: Date
        ) -> [LinearAgentSessionGrouping.Group] {
            let filter = selection ?? .view(.all)
            return grouping.groups(in: sessions.filter {
                filter.matches($0, today: today) && LinearAgentSessionView.matchesSearch($0, query: query)
            })
        }

        private func sidebar(
            counts: [LinearAgentSessionView: Int],
            projects: [LinearAgentSessionGrouping.Group],
            agents: [LinearAgentSessionGrouping.Group]
        ) -> some View {
            List(selection: $selection) {
                Section("Views") {
                    ForEach(LinearAgentSessionView.allCases) { view in
                        sidebarRow(view.title, count: counts[view, default: 0], tint: tint(for: view))
                            .tag(Filter.view(view))
                    }
                }
                sidebarSection("Projects", groups: projects)
                sidebarSection("Agents", groups: agents)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(LinUITheme.sidebar)
        }

        private func sidebarSection(
            _ title: String,
            groups: [LinearAgentSessionGrouping.Group]
        ) -> some View {
            Section(title) {
                ForEach(groups) { group in
                    sidebarRow(group.title, count: group.sessions.count)
                        .tag(Filter.group(group.id))
                }
            }
        }

        private func sidebarRow(_ title: String, count: Int, tint: Color? = nil) -> some View {
            HStack(spacing: 7) {
                if let tint {
                    Circle().fill(tint).frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
                    .help(title)
                Spacer(minLength: 4)
                Text(count, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(LinUITheme.secondaryText)
            }
            .accessibilityElement(children: .combine)
        }

        private func overview(
            counts: [LinearAgentSessionView: Int],
            groups: [LinearAgentSessionGrouping.Group],
            now: Date
        ) -> some View {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    ForEach(Self.metrics) { view in
                        metric(view, count: counts[view, default: 0])
                    }
                }
                .padding(.horizontal, 22)
                if let error = store.errorMessage {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(LinUITheme.warning)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 22)
                }
                sessionList(groups: groups, now: now)
            }
            .padding(.top, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(LinUITheme.list)
        }

        @ViewBuilder
        private func sessionList(
            groups: [LinearAgentSessionGrouping.Group],
            now: Date,
            compact: Bool = false
        ) -> some View {
            if groups.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: compact ? 12 : 20) {
                        ForEach(groups) { group in
                            section(group, now: now, compact: compact)
                        }
                    }
                    .padding(.horizontal, compact ? 12 : 22)
                    .padding(.top, compact ? 16 : 0)
                    .padding(.bottom, 20)
                }
                .background(LinUITheme.list)
            }
        }

        private var emptyState: some View {
            VStack {
                if store.sessions.isEmpty, store.lastRefreshedAt == nil, store.errorMessage == nil {
                    ProgressView("Loading sessions…")
                } else if store.sessions.isEmpty {
                    Text("No agent sessions")
                } else {
                    Text("No matching sessions")
                }
            }
            .foregroundStyle(LinUITheme.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        private func metric(_ view: LinearAgentSessionView, count: Int) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(count, format: .number)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(view == .running ? Color.primary : (tint(for: view) ?? .primary))
                Text(view == .needsMe ? "Awaiting your input" : view.title)
                    .foregroundStyle(LinUITheme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(LinUITheme.hairline)
            }
            .accessibilityElement(children: .combine)
        }

        private func section(
            _ group: LinearAgentSessionGrouping.Group,
            now: Date,
            compact: Bool
        ) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    if case .project = group.id {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(group.color.flatMap(Color.init(hex:)) ?? LinUITheme.tint(.gray))
                            .frame(width: 14, height: 14)
                            .accessibilityHidden(true)
                    }
                    Text(group.title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if !compact {
                        Text(groupSummary(group, now: now))
                            .font(.caption)
                            .foregroundStyle(LinUITheme.secondaryText)
                    }
                }
                .padding(.bottom, 7)
                ForEach(group.sessions) { session in
                    Divider().overlay(LinUITheme.hairline)
                    AgentSessionOverviewRow(
                        session: session,
                        now: now,
                        compact: compact,
                        isSelected: session.id == store.selectedID
                    ) {
                        store.select(session.id)
                    }
                }
            }
        }

        private func groupSummary(_ group: LinearAgentSessionGrouping.Group, now: Date) -> String {
            let counts = counts(in: group.sessions, today: now)
            var parts = [group.sessions.count == 1 ? "1 session" : "\(group.sessions.count) sessions"]
            for (view, suffix) in [
                (LinearAgentSessionView.running, "running"), (.needsMe, "needs you"), (.failed, "failed"),
            ] {
                if let count = counts[view], count > 0 {
                    parts.append("\(count) \(suffix)")
                }
            }
            return parts.joined(separator: " · ")
        }

        private func tint(for view: LinearAgentSessionView) -> Color? {
            switch view {
            case .needsMe: LinUITheme.tint(.yellow)
            case .running: LinUITheme.tint(.blue)
            case .failed: LinUITheme.tint(.red)
            case .finishedToday, .all: nil
            }
        }
    }

    private struct AgentSessionOverviewRow: View {
        var session: LinearAgentSession
        var now: Date

        var compact: Bool
        var isSelected: Bool
        var select: () -> Void

        var body: some View {
            HStack(spacing: 10) {
                Button(action: select) {
                    Group {
                        if compact {
                            compactRow
                        } else {
                            overviewRow
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                if !compact {
                    pullRequests
                        .frame(width: 76, alignment: .leading)
                    Text(RelativeTime.string(from: session.updatedAt, now: now))
                        .monospacedDigit()
                        .help(session.updatedAt.formatted())
                        .frame(width: 54, alignment: .trailing)
                        .foregroundStyle(LinUITheme.secondaryText)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 47)
            .background(isSelected ? LinUITheme.selectedFill : Color.clear)
        }

        private var compactRow: some View {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    issueIdentifier
                    Spacer(minLength: 4)
                    status
                }
                title
            }
        }

        private var overviewRow: some View {
            HStack(spacing: 10) {
                issueIdentifier.frame(width: 86, alignment: .leading)
                status.frame(width: 96, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    title
                    if let activity = session.latestActivity ?? session.plan
                        .first(where: { $0.status == .inProgress })?.content
                    {
                        Text(activity)
                            .font(.callout)
                            .foregroundStyle(LinUITheme.secondaryText)
                            .lineLimit(1)
                            .help(activity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    AvatarView(person: session.agent, size: 18)
                        .accessibilityHidden(true)
                    Text(session.agent.displayName)
                        .lineLimit(1)
                        .help(session.agent.displayName)
                }
                .frame(width: 104, alignment: .leading)
            }
        }

        private var issueIdentifier: some View {
            Text(session.issue?.identifier ?? "—")
                .font(.callout.monospaced())
                .foregroundStyle(LinUITheme.secondaryText)
                .lineLimit(1)
        }

        private var status: some View {
            AgentStatusPill(status: session.issueStatus, activeTint: LinUITheme.tint(.blue))
        }

        private var title: some View {
            let title = session.subtitle ?? "Session without an issue"
            return Text(title)
                .lineLimit(1)
                .help(title)
        }

        @ViewBuilder
        private var pullRequests: some View {
            let links = session.pullRequestLinks
            if let link = links.first {
                if links.count == 1 {
                    Link(link.title, destination: link.url)
                        .lineLimit(1)
                        .help(link.title)
                } else {
                    Menu("\(links.count) PRs") {
                        ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                            Link(link.title, destination: link.url)
                        }
                    }
                    .menuStyle(.borderlessButton)
                }
            } else {
                Text("—")
                    .foregroundStyle(LinUITheme.secondaryText)
                    .accessibilityLabel("No pull request")
            }
        }
    }
#endif
