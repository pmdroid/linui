import GitHubAPI
import LinearAPI
import LinUIAgent
import LinUICore
import SwiftUI

struct HomeBoardView: View {
    let workspace: LinearWorkspaces.Workspace?
    let githubTokens: GitHubTokenStore?
    let githubLogin: String?
    let reviewQueue: () -> ReviewQueue
    let hiddenProjects: Set<String>
    let selectedID: String?
    let open: (HomeRow, HomeDestination) -> Void

    @Environment(AgentSessionsCenter.self) private var agents: AgentSessionsCenter?
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage private var projects: String
    @AppStorage private var teams: String
    @AppStorage private var collapsed: String
    @State private var issues: [HomeIssue] = []
    @State private var fetchedReviews: [HomePullRequest] = []
    @State private var issueLoadError = false
    @State private var issueLoading = true

    init(
        workspaceID: String, workspace: LinearWorkspaces.Workspace?, githubTokens: GitHubTokenStore?,
        githubLogin: String?, reviewQueue: @escaping () -> ReviewQueue, hiddenProjects: Set<String>,
        selectedID: String?, open: @escaping (HomeRow, HomeDestination) -> Void
    ) {
        self.workspace = workspace
        self.githubTokens = githubTokens
        self.githubLogin = githubLogin
        self.reviewQueue = reviewQueue
        self.hiddenProjects = hiddenProjects
        self.selectedID = selectedID
        self.open = open
        _projects = AppStorage(wrappedValue: "", "home.projects.\(workspaceID)")
        _teams = AppStorage(wrappedValue: "", "home.teams.\(workspaceID)")
        _collapsed = AppStorage(wrappedValue: "", "home.collapsed.\(workspaceID)")
    }

    private var sessions: [LinearAgentSession] {
        let knownIssues = Set(issues.filter(\.isOwned).map(\.issue.id))
        let viewer = workspace?.account?.userID ?? agents?.linear?.viewerID
        return (agents?.linear?.sessions ?? []).filter { session in
            guard let issueID = session.issue?.id else { return false }
            return knownIssues.contains(issueID) || (viewer != nil && session.creator?.id == viewer)
        }
    }

    private var reviews: [PullRequestKey: ReviewRow] {
        let queue = reviewQueue()
        return Dictionary(
            (queue.reviewRequested + queue.authored).map { ($0.pullRequest.key, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            board(now: context.date)
        }
        .compactNavigationTitle("Home")
        .task(id: issuePollKey) { await pollIssues() }
        .task(id: reviewPollKey) {
            fetchedReviews = []
            await pollReviews()
        }
        .task(id: detailPollKey) { await refreshSessionActivity() }
    }

    private func board(now: Date) -> some View {
        let allRows = HomeBoard.rows(
            issues: issues, sessions: sessions, details: agents?.linear?.details ?? [:],
            pullRequests: homeReviews, now: now
        )
        let visible = HomeBoard.filter(allRows, projects: [], teams: [], hiddenProjects: hiddenProjects)
        let rows = HomeBoard.filter(visible, projects: Self.values(projects), teams: Self.values(teams))
        return VStack(spacing: 0) {
            header(visible)
            Divider()
            if rows.isEmpty {
                emptyBoard
            } else {
                List {
                    ForEach(HomeSection.allCases, id: \.self) { section in
                        let group = rows.filter { $0.section == section }
                        if !group.isEmpty {
                            Section {
                                if !Self.values(collapsed).contains(String(section.rawValue)) {
                                    ForEach(group) { row in
                                        HomeBoardRowView(
                                            row: row,
                                            now: now,
                                            selected: selectedID == row.id,
                                            open: open
                                        )
                                    }
                                }
                            } header: {
                                sectionHeader(section, count: group.count)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinUITheme.list)
    }

    private var emptyBoard: some View {
        Group {
            if workspace != nil, issueLoading {
                ProgressView("Loading work")
            } else if issueLoadError {
                ContentUnavailableView("Couldn’t load assigned work", systemImage: "exclamationmark.circle")
            } else {
                ContentUnavailableView(
                    projects.isEmpty && teams.isEmpty ? "No assigned work" : "No work matches your filters",
                    systemImage: "house"
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ rows: [HomeRow]) -> some View {
        var projectNames = [HomeBoard.noProject: "No project"]
        var teamNames = [HomeBoard.noTeam: "No team"]
        for row in rows {
            if let issue = row.issue,
               let id = issue.projectID
            {
                projectNames[id] = issue.projectName ?? "Project"
            }
            if let team = row.team {
                teamNames[team.id] = team.name
            }
        }
        return HStack {
            Text("Home").font(.headline)
            Spacer()
            filterMenu("Projects", options: projectNames, selection: $projects)
            filterMenu("Teams", options: teamNames, selection: $teams)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func filterMenu(
        _ title: String,
        options: [String: String],
        selection: Binding<String>
    ) -> some View {
        let selected = Self.values(selection.wrappedValue)
        return Menu {
            Button("All \(title.lowercased())") { selection.wrappedValue = "" }
            Divider()
            ForEach(
                options.keys.sorted { (options[$0] ?? "", $0) < (options[$1] ?? "", $1) },
                id: \.self
            ) { id in
                Toggle(options[id] ?? id, isOn: Binding {
                    Self.values(selection.wrappedValue).contains(id)
                } set: { isOn in
                    Self.set(id, included: isOn, in: selection)
                })
            }
        } label: {
            Text(selected.isEmpty ? title : "\(title) (\(selected.count))")
        }
        .fixedSize()
        .controlSize(.small)
    }

    private func sectionHeader(_ section: HomeSection, count: Int) -> some View {
        let key = String(section.rawValue)
        let expanded = !Self.values(collapsed).contains(key)
        return Button {
            Self.set(key, included: expanded, in: $collapsed)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .foregroundStyle(.secondary)
                Image(systemName: section.symbol)
                Text(section.title)
                Text(count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .font(.caption.weight(.semibold))
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .textCase(nil)
    }

    private static func values(_ string: String) -> Set<String> {
        Set(string.split(separator: "\n").map(String.init))
    }

    private static func set(_ id: String, included: Bool, in binding: Binding<String>) {
        var values = values(binding.wrappedValue)
        if included {
            values.insert(id)
        } else {
            values.remove(id)
        }
        binding.wrappedValue = values.sorted().joined(separator: "\n")
    }
}

private struct HomeBoardRowView: View {
    let row: HomeRow
    let now: Date
    let selected: Bool
    let open: (HomeRow, HomeDestination) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if let destination = row.destination {
                    open(row, destination)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: row.section.symbol)
                        .accessibilityHidden(true)
                    Text(row.identifier).monospaced().foregroundStyle(.secondary)
                    Text(row.title).fontWeight(.medium)
                    Spacer(minLength: 4)
                    Text(row.status)
                        .foregroundStyle(row.section == .needsYou ? Color.orange : Color.secondary)
                }
                .contentShape(Rectangle())
                .help(row.status)
            }
            .buttonStyle(.plain)
            if let action = row.action {
                Button(actionTitle(action)) { open(row, action) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(LinUITheme.accent)
            }
            Text(age).monospacedDigit().foregroundStyle(.secondary)
                .frame(minWidth: 48, alignment: .trailing)
                .accessibilityLabel("Updated \(age) ago")
        }
        .font(.caption)
        .lineLimit(1)
        .listRowBackground(selected ? Color.accentColor.opacity(0.15) : Color.clear)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func actionTitle(_ destination: HomeDestination) -> String {
        if case .agent = destination {
            return "Answer"
        }
        return "Review"
    }

    private var age: String {
        let minutes = Int(max(0, now.timeIntervalSince(row.updatedAt)) / 60)
        if minutes >= 1440 {
            return "\(minutes / 1440)d"
        }
        if minutes >= 60 {
            return "\(minutes / 60)h \(minutes % 60)m"
        }
        return "\(minutes)m"
    }
}

private extension HomeBoardView {
    var issuePollKey: String {
        "\(workspace?.account?.userID ?? ""):\(scenePhase == .active)"
    }

    var reviewPollKey: String {
        "\(githubLogin ?? ""):\(scenePhase == .active)"
    }

    var detailPollKey: [LinearAgentSession] {
        guard scenePhase == .active else { return [] }
        return Array(sessions.filter {
            $0.dismissedAt == nil && [.active, .awaitingInput, .error].contains($0.status)
        }.prefix(24))
    }

    var homeReviews: [HomePullRequest] {
        let keys = Set(fetchedReviews.map(\.row.pullRequest.key))
        let fallback = reviews.values.filter { !keys.contains($0.pullRequest.key) }.map {
            HomePullRequest(
                row: $0,
                state: .waiting($0.pullRequest.isDraft ? "Draft pull request" : "Waiting for review")
            )
        }
        return fetchedReviews.map { pr in
            var result = pr
            if reviews[pr.row.pullRequest.key]?.tab == .reviewRequested {
                result.row.tab = .reviewRequested
            } else {
                result.row.tab = .authored
            }
            return result
        } + fallback
    }

    func pollIssues() async {
        guard scenePhase == .active, let workspace else { return }
        let transport = AuthorizedTransport(tokenStore: workspace.tokenStore, base: URLSessionTransport())
        let client = LinearHomeIssues(transport: transport)
        var viewerID = workspace.account?.userID
        while !Task.isCancelled {
            var delay: TimeInterval = 60
            do {
                if viewerID == nil {
                    let account = try await LinearViewerClient(transport: transport).fetchAccount()
                    viewerID = account.userID
                }
                if let viewerID {
                    let related = Set((agents?.linear?.sessions ?? []).filter { $0.creator?.id == viewerID }
                        .compactMap { $0.issue?.id })
                    let linked = reviews.values.compactMap { $0.primaryIssue?.id }
                        + fetchedReviews.compactMap { $0.row.primaryIssue?.id }
                    let latest = try await client.fetch(
                        viewerID: viewerID, delegatedIDs: related, linkedIDs: Set(linked)
                    )
                    try Task.checkCancellation()
                    issues = latest
                    issueLoadError = false
                }
            } catch {
                if Task.isCancelled {
                    return
                }
                issueLoadError = true
                if case let LinearClientError.rateLimited(limit, _) = error {
                    delay = max(
                        delay,
                        limit.retryAfter ?? delay,
                        limit.snapshot?.exhaustedUntil?.timeIntervalSinceNow ?? 0
                    )
                }
            }
            issueLoading = false
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    func pollReviews() async {
        guard scenePhase == .active, let workspace, let githubTokens, githubLogin != nil else { return }
        let client = GitHubHomePullRequests(
            transport: GitHubAuthorizedTransport(tokenStore: githubTokens, base: URLSessionTransport())
        )
        let linker = LinearPullRequestLinker(
            transport: AuthorizedTransport(tokenStore: workspace.tokenStore, base: URLSessionTransport())
        )
        var recent: [ReviewPullRequest] = []
        var nextSearch = Date.distantPast
        while !Task.isCancelled {
            var delay: TimeInterval = 60
            do {
                if Date() >= nextSearch {
                    recent = try await client
                        .recentMerges(since: Date().addingTimeInterval(-HomeBoard.mergeWindow))
                    nextSearch = Date().addingTimeInterval(180)
                }
                let rows = reviews
                let linked = linkedPullRequests
                let keys = Set(rows.keys).union(recent.map(\.key)).union(linked.keys)
                let fetched = try await client.fetch(keys: keys, rows: rows)
                let unknown = fetched
                    .filter { $0.row.primaryIssue == nil && linked[$0.row.pullRequest.key] == nil }
                let links = await (try? linker.links(for: unknown.map(\.row.pullRequest.key))) ?? []
                let byKey = Dictionary(grouping: links, by: \.key)
                try Task.checkCancellation()
                fetchedReviews = fetched.map { pr in
                    var result = pr
                    if result.row.primaryIssue == nil {
                        let key = result.row.pullRequest.key
                        result.row.linkedIssues = linked[key].map { [$0] } ?? byKey[key, default: []]
                            .map(\.issue)
                    }
                    return result
                }
            } catch {
                if Task.isCancelled {
                    return
                }
                if case let ReviewFetchError.rateLimited(retryAfter, budget) = error {
                    delay = max(
                        delay,
                        retryAfter ?? delay,
                        budget?.exhaustedUntil(cost: 1)?.timeIntervalSinceNow ?? 0
                    )
                }
            }
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    var linkedPullRequests: [PullRequestKey: LinkedIssue] {
        var links: [PullRequestKey: LinkedIssue] = [:]
        for issue in issues where issue.isOwned {
            for key in issue.pullRequests {
                links[key] = issue.issue
            }
        }
        let known = Dictionary(
            issues.map { ($0.issue.id, $0.issue) },
            uniquingKeysWith: { first, _ in first }
        )
        for session in sessions {
            guard let issue = session.issue else { continue }
            let linked = known[issue.id] ?? LinkedIssue(
                id: issue.id, identifier: issue.identifier, title: issue.title, url: issue.url
            )
            for link in session.pullRequestLinks {
                if let key = PullRequestKey(url: link.url) {
                    links[key] = linked
                }
            }
        }
        return links
    }

    func refreshSessionActivity() async {
        guard let store = agents?.linear else { return }
        for session in detailPollKey {
            guard !Task.isCancelled else { return }
            if let detail = store.details[session.id],
               detail.session.updatedAt >= session.updatedAt
            {
                continue
            }
            await store.refreshDetail(id: session.id)
        }
    }
}
