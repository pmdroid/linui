import LinearAPI
import LinUIAgent
import LinUICore
import SwiftUI

extension IssueDetailStore {
    /// Loads issues from Linear with the signed-in user's token.
    /// `AuthorizedTransport` adds the bearer token and refreshes it on a 401.
    /// `restored` issues come from the offline cache, and `cache` keeps each
    /// fetched issue for the next launch.
    static func linear(
        tokenStore: TokenStore,
        transport: any HTTPTransport = URLSessionTransport(),
        restored: [IssueDetail] = [],
        cache: WorkspaceCacheSync? = nil
    ) -> IssueDetailStore {
        let authorized = AuthorizedTransport(tokenStore: tokenStore, base: transport)
        return IssueDetailStore(
            fetcher: LinearIssueDetailFetcher(transport: authorized),
            restored: restored,
            persistence: cache
        )
    }
}

/// Shows the selected issue, pull request, or standalone notification message.
struct IssueDetailView: View {
    var item: InboxItem?
    var store: IssueDetailStore
    var replies: ReplyComposer
    var initialPullRequest: IssueAttachment?

    /// Threads whose Reply button was clicked. Kept across notifications.
    @State private var openThreads: Set<String> = []

    var body: some View {
        Group {
            if let item, item.opensPullRequest {
                PullRequestNotificationView(item: item, store: store)
                    .id(item.id)
            } else if let item {
                // A fresh identity per notification resets tab, scroll, and load state.
                IssueDetailContent(
                    item: item,
                    store: store,
                    replies: replies,
                    openThreads: $openThreads,
                    initialPullRequest: initialPullRequest
                )
                .id(item.id)
            } else {
                ContentUnavailableView(
                    "No notification selected",
                    systemImage: "tray",
                    description: Text("Choose a row to read the message and the issue.")
                )
            }
        }
        .background(LinUITheme.detail)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .compactNavigationTitle(item?.issueIdentifier ?? "Notification")
    }
}

/// Loads the notification's issue when it is selected. A cached issue draws
/// on the first frame and is replaced when the background refresh lands.
struct IssueDetailContent: View {
    let item: InboxItem
    let store: IssueDetailStore
    let replies: ReplyComposer
    @Binding var openThreads: Set<String>

    @State var snapshot: IssueDetailSnapshot?
    @State var tab: IssueDetailTab
    @State var agentSessionID: String?
    @State var agentPullRequest: IssueAttachment?
    @Environment(AgentSessionsCenter.self) var agents: AgentSessionsCenter?
    @Environment(\.openAgentSession) var openAgentSession
    /// Nil until the Properties button is used: shown beside the issue in
    /// regular width, hidden on iPhone, where the inspector is a sheet.
    @State private var showsInspector: Bool?
    @State private var scrolledToCommentID: String?

    @Environment(\.openURL) private var openURL
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    init(
        item: InboxItem,
        store: IssueDetailStore,
        replies: ReplyComposer,
        openThreads: Binding<Set<String>>,
        initialPullRequest: IssueAttachment? = nil
    ) {
        self.item = item
        self.store = store
        self.replies = replies
        _openThreads = openThreads
        _tab = State(initialValue: initialPullRequest == nil ? Self.notificationTab(item) : .review)
        _agentPullRequest = State(initialValue: initialPullRequest)
        _agentSessionID = State(initialValue: item.agentSessionID)
    }

    var body: some View {
        Group {
            if let detail, selectedTab(for: detail) == .agent {
                issueSection
                    .padding(22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                scrollingIssue
            }
        }
        .modifier(AgentNotificationFocus(content: self))
        .inspector(isPresented: inspectorBinding) {
            inspector
                .inspectorColumnWidth(min: 220, ideal: 260, max: 340)
        }
        .toolbar {
            if item.issueID != nil {
                ToolbarItem {
                    Button {
                        showsInspector = !isInspectorShown
                    } label: {
                        Label("Properties", systemImage: "sidebar.right")
                    }
                    .help(isInspectorShown ? "Hide properties" : "Show properties")
                }
            }
        }
        .task(id: agents?.linear.map(ObjectIdentifier.init)) {
            if item.issueID != nil {
                await agents?.linear?.loadHistory()
            }
        }
        .task(id: item.issueID) {
            await load()
        }
    }

    private var scrollingIssue: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if item.issueID != nil {
                        issueSection
                    } else {
                        NotificationMessageView(item: item, replies: replies)
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: scrollTrigger, initial: true) {
                scrollToNotifiedComment(with: proxy)
            }
            .onChange(of: tab, initial: true) {
                scrollToReview(tab, with: proxy)
            }
        }
    }

    // MARK: Loading

    var detail: IssueDetail? {
        guard let issueID = item.issueID else {
            return nil
        }
        if let snapshot, snapshot.issueID == issueID, let detail = snapshot.detail {
            return detail
        }
        return store.cachedDetail(id: issueID)
    }

    private func load() async {
        guard let issueID = item.issueID else {
            return
        }
        for await next in store.snapshots(for: issueID) {
            snapshot = next
        }
    }

    private func retry() {
        snapshot = nil
        Task {
            await load()
        }
    }

    // MARK: Issue

    private var issueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let message = snapshot?.errorMessage {
                errorBanner(message)
            }
            if let detail {
                tabBar(for: detail)
                    .id(Self.tabBarID)
                tabContent(for: detail)
            } else if snapshot?.errorMessage == nil {
                ProgressView("Loading issue…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(detail?.identifier ?? item.issueIdentifier ?? "Issue")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LinUITheme.accent)
                if let detail {
                    StateDot(color: detail.stateColor, type: detail.stateType, size: 9)
                    Text(detail.stateName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if snapshot?.isRefreshing == true, detail != nil {
                    ProgressView()
                        .controlSize(.mini)
                        .help("Refreshing")
                }
                Spacer()
                if let url = detail?.url {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Open in Linear", systemImage: "arrow.up.right.square")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .help("Open \(detail?.identifier ?? "the issue") in Linear (⇧⌘O)")
                }
            }
            Text(detail?.title ?? item.title)
                .font(.title2.weight(.semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(detail == nil ? message : "Showing a saved copy. \(message)")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Retry", action: retry)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.yellow.opacity(0.12)))
    }

    // MARK: Tabs

    private func selectedTab(for detail: IssueDetail) -> IssueDetailTab {
        if tab == .review, reviewDetail(detail).linkedPullRequests.isEmpty {
            return .overview
        }
        return tab
    }

    private func tabBar(for detail: IssueDetail) -> some View {
        let selected = selectedTab(for: detail)
        return HStack(spacing: 4) {
            ForEach(IssueDetailTab.allCases.filter { $0 != .agent || hasAgent(detail) }) { candidate in
                let isEnabled = candidate != .review || !reviewDetail(detail).linkedPullRequests.isEmpty
                Button {
                    tab = candidate
                } label: {
                    tabLabel(candidate, detail: detail)
                        .font(.callout.weight(selected == candidate ? .semibold : .regular))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule()
                            .fill(selected == candidate ? LinUITheme.selectedFill : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .help(isEnabled ? candidate.title : "Review needs a linked GitHub pull request")
                .accessibilityAddTraits(selected == candidate ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.top, 4)
    }

    func title(of tab: IssueDetailTab, in detail: IssueDetail) -> String {
        switch tab {
        case .overview, .agent:
            return tab.title
        case .review:
            let count = reviewDetail(detail).linkedPullRequests.count
            return count == 0 ? tab.title : "\(tab.title) · \(count)"
        case .activity:
            return comments(of: detail).isEmpty ? tab.title : "\(tab.title) · \(comments(of: detail).count)"
        }
    }

    @ViewBuilder
    private func tabContent(for detail: IssueDetail) -> some View {
        switch selectedTab(for: detail) {
        case .overview:
            if hasAgent(detail) {
                IssueAgentOverview(
                    session: IssueAgentSessions.selected(from: sessions(for: detail)),
                    delegate: detail.delegate,
                    open: viewAgentSession
                )
            }
            IssueOverviewView(detail: detail)
        case .agent:
            IssueAgentTab(
                issue: detail,
                delegate: detail.delegate,
                sessions: sessions(for: detail),
                store: agents?.linear,
                selectedID: $agentSessionID,
                notificationPending: item.opensAgentSession && agentSessionID == nil,
                openReview: {
                    agentPullRequest = $0
                    tab = .review
                }
            )
        case .review:
            IssueReviewView(detail: reviewDetail(detail), initialPullRequestID: preferredReviewID(in: detail))
        case .activity:
            activity(detail)
        }
    }

    /// Loaded comments plus replies sent from this window that Linear has not returned yet.
    private func comments(of detail: IssueDetail) -> [IssueComment] {
        issueThreads(detail).flatMap(\.comments)
    }

    @ViewBuilder
    private func activity(_ detail: IssueDetail) -> some View {
        let threads = issueThreads(detail)
        if threads.isEmpty {
            Text("No comments yet.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            // A reply to the notified comment goes to the top of its thread.
            let notifiedThread = item.issueID == detail.id ? item.replyTarget?.parentID : nil
            VStack(alignment: .leading, spacing: 12) {
                ForEach(threads) { thread in
                    CommentThreadView(
                        thread: thread,
                        issueID: detail.id,
                        notifiedCommentID: item.commentID,
                        isNotifiedThread: thread.id == notifiedThread,
                        composer: replies,
                        isOpen: openThreads.contains(thread.id),
                        open: { _ = openThreads.insert(thread.id) }
                    )
                }
            }
        }
    }

    /// The Review tab's diff is as tall as the column, so choosing the tab
    /// scrolls the tab bar to the top and the diff fills the rest.
    private static let tabBarID = "issue-detail-tab-bar"

    private func scrollToReview(_ newTab: IssueDetailTab, with proxy: ScrollViewProxy) {
        guard newTab == .review else {
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            proxy.scrollTo(Self.tabBarID, anchor: .top)
        }
    }

    // MARK: Highlighted comment

    private struct ScrollTrigger: Equatable {
        var tab: IssueDetailTab
        var hasTarget: Bool
    }

    private var scrollTrigger: ScrollTrigger {
        let loaded = detail.map(comments(of:)) ?? []
        let hasTarget = item.commentID.map { target in loaded.contains { $0.id == target } } ?? false
        return ScrollTrigger(tab: tab, hasTarget: hasTarget)
    }

    /// Scrolls the notified comment to the middle once it is on screen in the
    /// Activity tab. Leaving the tab and coming back scrolls to it again.
    private func scrollToNotifiedComment(with proxy: ScrollViewProxy) {
        guard tab == .activity else {
            scrolledToCommentID = nil
            return
        }
        guard let target = item.commentID, scrollTrigger.hasTarget, scrolledToCommentID != target else {
            return
        }
        scrolledToCommentID = target
        Task { @MainActor in
            // Let the thread lay out before scrolling to it.
            await Task.yield()
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(target, anchor: .center)
            }
        }
    }

    // MARK: Inspector

    private var inspectorBinding: Binding<Bool> {
        Binding(
            get: { isInspectorShown && item.issueID != nil },
            set: { (shown: Bool) in showsInspector = shown }
        )
    }

    private var isInspectorShown: Bool {
        #if os(iOS)
            showsInspector ?? (horizontalSizeClass != .compact)
        #else
            showsInspector ?? true
        #endif
    }

    @ViewBuilder
    private var inspector: some View {
        if let detail {
            IssueInspectorView(detail: detail) {
                agentInspector(for: detail)
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
