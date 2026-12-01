import Foundation
import GitHubAPI
import LinearAPI
import LinUIAgent
import LinUICore
import Observation

/// The inbox for the whole app, shared by the main window, the menu bar and
/// local notifications.
///
/// It follows `AuthSession.inboxScope`:
/// - signed in, it restores the selected workspace's offline cache, then
///   polls Linear through that workspace's token store, so token refresh
///   keeps running too. Switching workspaces stops that poller and starts
///   one for the other workspace, with its own cache and controller, so no
///   row of one workspace shows in another.
/// - in the sample workspace, it polls the sample inbox
/// - signed out, it polls nothing
///
/// Polling and the optimistic `InboxController` live here rather than in a
/// window, so closing the main window doesn't stop them and the menu bar
/// badge always matches the sidebar. Poll intervals come from `UserDefaults`
/// and apply as soon as Settings changes them.
@MainActor
@Observable
public final class AppInbox {
    public let session: AuthSession
    /// The inbox being polled. Nil while restoring and when signed out.
    public private(set) var sync: InboxSync?
    /// The rows as shown everywhere: the latest poll with read, snooze and
    /// archive changes on top. Nil exactly when `sync` is.
    public private(set) var controller: InboxController?
    /// The Linear workspace `sync` polls. Nil in the sample workspace and
    /// when `sync` is nil. The window takes its token store and cache from
    /// here, so they always belong to the rows it shows.
    public private(set) var workspace: LinearWorkspaces.Workspace?
    /// The offline cache the signed-in inbox started from. The window seeds
    /// its issue store with the cached issues.
    public private(set) var snapshot: WorkspaceSnapshot?
    /// The account's mute and archive rules. Every change reaches the
    /// controller (lists, counts, menu bar), the Reviews bucket (through the
    /// controller) and local notifications at once.
    public let rules: InboxRules
    /// The account's triage agent settings (Settings › Agent). Scoped to the
    /// signed-in user like `rules`, and off until the user turns it on.
    public let agent: AgentPreferences
    /// Offers mute rules learned from what the user archives or ignores.
    /// Only its offer's Hide button adds a rule.
    public let ruleSuggestions: MuteRuleSuggester
    /// Agent triage suggestions for `controller`'s rows. Nil exactly when
    /// `controller` is. Signed in, it uses the backend Settings › Agent
    /// selects (none while the agent is off); the sample workspace always
    /// uses `SampleTriageBackend`, which runs offline.
    public private(set) var triage: TriageCoordinator?
    /// One line from each pull request's Guide on the rows about it, while
    /// the agent is on. Signed in only: nil in the sample workspace and
    /// exactly when `triage` is.
    public private(set) var guides: GuideSummaryCoordinator?
    public let debugCapture: InboxResponseCapture
    /// Local agent runs (triage, Guides, suggestions) for the Agent sessions
    /// panel. Records only while the agent is active; scoped to the user.
    public let agentRuns: AgentRunLog

    @ObservationIgnored private let notifier: InboxNotifier?
    /// The GitHub account pull request heads and diffs are read with.
    @ObservationIgnored let githubTokens: GitHubTokenStore?
    /// Where Guides are kept by pull request head.
    @ObservationIgnored let guideStore: any GuideStore
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private var followedState: AuthSession.State?
    @ObservationIgnored private var followedScope: AuthSession.InboxScope?
    /// Bumped on every scope change, so a slow cache restore for an old
    /// sign-in or workspace doesn't install its inbox.
    @ObservationIgnored private var generation = 0
    /// False until the app reports that it is frontmost; a login launch
    /// may never be.
    @ObservationIgnored private var isAppActive = false
    @ObservationIgnored private var configuration: PollConfiguration
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var defaultsObserver: (any NSObjectProtocol)?
    /// The agent settings the live triage backend was built from.
    @ObservationIgnored private(set) var triageSettings: AgentSettings?
    /// The backend built from `triageSettings`, shared by triage, Guide
    /// summaries and Review tab Guides.
    @ObservationIgnored private(set) var agentBackend: (any AgentBackend)?

    /// - Parameters:
    ///   - notifier: gets every poll and the controller, so banners and
    ///     their Mark read button work with no window open.
    ///   - githubTokens: the GitHub account for Guide summaries on inbox
    ///     rows. Nil leaves them off.
    ///   - guideStore: where Guides are kept. Nil uses
    ///     `FileGuideStore.standard()` (in Caches, purged on sign-out).
    ///   - agentRunStore: where finished agent runs are saved (under
    ///     Account, purged on sign-out). Nil keeps them in memory.
    public init(
        session: AuthSession,
        notifier: InboxNotifier? = nil,
        defaults: UserDefaults = .standard,
        githubTokens: GitHubTokenStore? = nil,
        guideStore: (any GuideStore)? = nil,
        agentRunStore: (any AgentRunStore)? = FileAgentRunStore.standard()
    ) {
        self.session = session
        self.notifier = notifier
        self.githubTokens = githubTokens
        self.guideStore = guideStore ?? FileGuideStore.standard() ?? InMemoryGuideStore()
        self.defaults = defaults
        rules = InboxRules(store: InboxRuleStore(defaults: defaults))
        agent = AgentPreferences(store: AgentSettingsStore(defaults: defaults))
        agentRuns = AgentRunLog(store: agentRunStore)
        ruleSuggestions = MuteRuleSuggester(rules: rules, store: MuteRuleSuggestionStore(defaults: defaults))
        configuration = Self.configuration(from: defaults)
        debugCapture = InboxResponseCapture(isEnabled: DebugPreferences.developerMode(in: defaults))
    }

    /// Restores the sign-in and starts following it. Call once at launch,
    /// before any window opens; later calls do nothing.
    public func start() {
        guard !isStarted else {
            return
        }
        isStarted = true
        let session = session
        Task { await session.run() }
        followSession()
        followAccount()
        followRules()
        followAgent()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            guard let self else {
                return
            }
            MainActor.assumeIsolated {
                self.applySettings()
            }
        }
    }

    /// Unread rows in the whole inbox: the menu bar badge. It counts the
    /// rows the popover's All list draws from (unread, not muted, archived or
    /// snoozed, not in a muted or hidden project), which is also the
    /// sidebar's All count, including changes still on their way to Linear.
    public var unreadCount: Int {
        MenuBarFeed.unreadCount(controller?.attentionItems ?? [])
    }

    /// Polls on the fast interval while LinUI is the active app, and on the
    /// slow one otherwise (including when only the menu bar is in use).
    public func setAppActive(_ active: Bool) {
        guard isAppActive != active else {
            return
        }
        isAppActive = active
        sync?.setActivity(activity)
    }

    private var activity: AppActivity {
        isAppActive ? .active : .inactive
    }

    /// One poll for an iOS background app refresh (`BGAppRefreshTask`).
    /// Returns when the rows, the offline cache and local notifications are
    /// updated, or when the task is cancelled. Returns the earliest date to
    /// ask iOS for the next refresh.
    ///
    /// A refresh can launch the app in the background, so this first waits a
    /// few seconds for the saved sign-in and the cache to be restored.
    public func refreshInBackground() async -> Date {
        var waited = 0
        while sync == nil, session.state == .restoring || session.state == .signedIn,
              waited < 50, !Task.isCancelled
        {
            try? await Task.sleep(for: .milliseconds(200))
            waited += 1
        }
        let blockedUntil = await sync?.pollInBackground()
        return nextBackgroundRefreshDate(blockedUntil: blockedUntil)
    }

    /// The earliest date to ask iOS for the next background refresh: the
    /// background poll interval, at least 15 minutes, and not inside a
    /// rate-limit backoff.
    public func nextBackgroundRefreshDate(now: Date = Date(), blockedUntil: Date? = nil) -> Date {
        BackgroundRefreshPolicy.earliestBeginDate(
            now: now,
            configuration: configuration,
            blockedUntil: blockedUntil ?? sync?.blockedUntil
        )
    }

    /// Re-registers after every change, because observation tracking fires once.
    private func followSession() {
        let (state, scope) = withObservationTracking {
            (session.state, session.inboxScope)
        } onChange: { [weak self] in
            guard let self else {
                return
            }
            Task { @MainActor in
                self.followSession()
            }
        }
        follow(state, scope: scope)
    }

    /// Scopes the rules and agent settings to the selected workspace's Linear
    /// user once the account loads. Another workspace's user gets its own
    /// (`claim(userID:)` stashes the previous user's).
    private func followAccount() {
        let userID = withObservationTracking {
            session.account?.userID
        } onChange: { [weak self] in
            guard let self else {
                return
            }
            Task { @MainActor in
                self.followAccount()
            }
        }
        if let userID {
            rules.claim(userID: userID)
            agent.claim(userID: userID)
            agentRuns.claim(userID: userID)
            ruleSuggestions.claim(userID: userID)
            if session.state == .signedIn {
                triage?.claim(viewerID: userID)
            }
        }
    }

    /// Rebuilds the live triage backend when Settings › Agent changes it.
    private func followAgent() {
        let settings = withObservationTracking {
            agent.settings
        } onChange: { [weak self] in
            guard let self else {
                return
            }
            Task { @MainActor in
                self.followAgent()
            }
        }
        agentRuns.configure(isRecording: settings.isActive, keepsDiffs: settings.keepsSessionDiffs)
        applyAgentSettings(settings)
    }

    /// Only a backend change restarts the agent; the preferences text is
    /// read for every prompt (`TriageCoordinator.triagePreferences`).
    func applyAgentSettings(_ settings: AgentSettings) {
        let backend = settings.backendConfiguration
        guard let triage, session.state == .signedIn, backend != triageSettings else {
            return
        }
        triageSettings = backend
        // Triage, Guide summaries and Review tab Guides share one backend, so
        // one agent process runs.
        let made = AgentBackends.make(for: settings)
        agentBackend = made
        triage.setBackend(made, agentName: settings.backend.agentName)
        guides?.setGenerator(GuideGenerator(settings: settings, backend: made, runs: agentRuns))
    }

    /// Hands edited rules and shown-anyway exceptions to the controller as
    /// soon as they change.
    private func followRules() {
        let current = withObservationTracking {
            (rules.rules, rules.exceptions)
        } onChange: { [weak self] in
            guard let self else {
                return
            }
            Task { @MainActor in
                self.followRules()
            }
        }
        controller?.setRules(current.0, exceptions: current.1)
        triage?.inboxDidChange()
    }

    private func follow(_ state: AuthSession.State, scope: AuthSession.InboxScope) {
        if state != followedState {
            followedState = state
            if state == .signedOut {
                // Sign-out deleted the saved rules and agent settings with the account data.
                rules.reset()
                agent.reset()
                agentRuns.reset()
                ruleSuggestions.reset()
            }
        }
        guard scope != followedScope else {
            return
        }
        followedScope = scope
        generation += 1
        sync?.stop()
        sync = nil
        workspace = nil
        triage?.shutdown()
        triage = nil
        guides?.shutdown()
        guides = nil
        triageSettings = nil
        agentBackend = nil
        controller = nil
        snapshot = nil
        switch scope {
        case let .workspace(id):
            if let workspace = session.workspaces.workspace(id) {
                restoreThenPoll(workspace, generation: generation)
            }
        case .sample:
            install(.sample(), for: nil)
        case .none:
            break
        }
    }

    /// Reading the cache is local and quick; the first poll then reconciles it.
    private func restoreThenPoll(_ workspace: LinearWorkspaces.Workspace, generation: Int) {
        Task {
            let restored = await workspace.cache?.restore()
            guard generation == self.generation else {
                return
            }
            snapshot = restored
            install(
                .linear(
                    tokenStore: workspace.tokenStore,
                    initialItems: restored?.items ?? [],
                    cache: workspace.cache,
                    capture: debugCapture
                ),
                for: workspace
            )
        }
    }

    /// - Parameter workspace: the Linear workspace `sync` polls; nil for the
    ///   sample workspace.
    private func install(_ sync: InboxSync, for workspace: LinearWorkspaces.Workspace?) {
        let sample = workspace == nil
        let controller = InboxController(
            items: sync.items,
            actions: sync.actions,
            rules: rules.rules,
            exceptions: rules.exceptions,
            onConfirmed: { [weak sync] in sync?.refreshNow() }
        )
        let triage = workspace.map { liveTriage(for: controller, tokenStore: $0.tokenStore) }
            ?? Self.sampleTriage(for: controller)
        let guides = sample ? nil : liveGuides(for: controller, triage: triage)
        let notifier = notifier
        let rules = rules
        sync.onSynced = { [weak controller, weak triage, weak guides, weak rules] items, diff in
            guard let controller else {
                return
            }
            // A Mac that slept through a project mute's end unmutes it here.
            rules?.pruneExpired()
            controller.applyPoll(items)
            triage?.inboxDidChange()
            guides?.inboxDidChange()
            // Muted projects stay listed but don't alert either.
            let quiet = InboxRuleEngine.evaluate(
                items,
                rules: controller.rules,
                exceptions: controller.exceptions
            ).quietIDs
            notifier?.didPoll(items: items, diff: diff, hiddenIDs: quiet)
        }
        notifier?.connect(controller: controller, actions: sync.actions)
        learn(from: controller, triage: triage)
        self.sync = sync
        self.workspace = workspace
        self.controller = controller
        self.triage = triage
        self.guides = guides
        if !sample {
            applyAgentSettings(agent.settings)
            if let userID = session.account?.userID {
                triage.claim(viewerID: userID)
            }
        }
        sync.start(configuration: configuration, activity: activity)
    }

    /// Archives and confirmed Ignore suggestions feed the rule suggester,
    /// and every triage prompt carries the saved preferences.
    private func learn(from controller: InboxController, triage: TriageCoordinator) {
        let suggestions = ruleSuggestions
        controller.onUserArchive = { [weak suggestions] items in
            suggestions?.record(items, as: .archived)
        }
        controller.onArchiveReverted = { [weak suggestions] ids in
            suggestions?.forget(itemIDs: ids)
        }
        triage.ruleSuggestions = suggestions
        let agent = agent
        triage.triagePreferences = { [weak agent] in
            agent?.settings.triagePreferences ?? ""
        }
    }

    /// Triage for the signed-in inbox. The backend comes from the agent
    /// settings (`applyAgentSettings`); it starts once the account loads.
    private func liveTriage(for controller: InboxController, tokenStore: TokenStore) -> TriageCoordinator {
        let authorized = AuthorizedTransport(tokenStore: tokenStore, base: URLSessionTransport())
        let triage = TriageCoordinator(
            inbox: controller,
            backend: nil,
            agentName: agent.settings.backend.agentName,
            assigner: LinearIssueAssigner(transport: authorized),
            memory: TriageMemory(defaults: defaults)
        )
        let cached = snapshot?.issues ?? [:]
        triage.issueDetails = { cached[$0] }
        triage.runs = agentRuns
        return triage
    }

    private func applySettings() {
        applyDebugCapture()
        let updated = Self.configuration(from: defaults)
        guard updated != configuration else {
            return
        }
        configuration = updated
        sync?.updateConfiguration(updated)
    }

    private static func configuration(from defaults: UserDefaults) -> PollConfiguration {
        let fallback = PollConfiguration.default
        return .fromSettings(
            activeSeconds: defaults.object(forKey: PollSettings.activeIntervalKey) as? Double
                ?? fallback.activeInterval,
            inactiveSeconds: defaults.object(forKey: PollSettings.inactiveIntervalKey) as? Double
                ?? fallback.inactiveInterval
        )
    }
}
