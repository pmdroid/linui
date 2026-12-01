import Foundation
import LinUIAgent
import LinUICore
import Observation

/// The inbox for the whole app, shared by the main window, the menu bar and
/// local notifications.
///
/// It follows `AuthSession`:
/// - signed in, it restores the offline cache, then polls Linear through the
///   token store, so token refresh keeps running too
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

    @ObservationIgnored private let notifier: InboxNotifier?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var followedState: AuthSession.State?
    /// Bumped on every state change, so a slow cache restore for an old
    /// sign-in doesn't install its inbox.
    @ObservationIgnored private var generation = 0
    /// False until the app reports that it is frontmost; a login launch
    /// may never be.
    @ObservationIgnored private var isAppActive = false
    @ObservationIgnored private var configuration: PollConfiguration
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var defaultsObserver: (any NSObjectProtocol)?

    /// - Parameter notifier: gets every poll and the controller, so banners
    ///   and their Mark read button work with no window open.
    public init(session: AuthSession, notifier: InboxNotifier? = nil, defaults: UserDefaults = .standard) {
        self.session = session
        self.notifier = notifier
        self.defaults = defaults
        rules = InboxRules(store: InboxRuleStore(defaults: defaults))
        agent = AgentPreferences(store: AgentSettingsStore(defaults: defaults))
        configuration = Self.configuration(from: defaults)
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

    /// Unread rows in the whole inbox: the menu bar badge. It is the
    /// sidebar's All count, including changes still on their way to Linear.
    public var unreadCount: Int {
        controller?.outline.all.unreadCount ?? 0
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
        let state = withObservationTracking {
            session.state
        } onChange: { [weak self] in
            guard let self else {
                return
            }
            Task { @MainActor in
                self.followSession()
            }
        }
        follow(state)
    }

    /// Scopes the rules and agent settings to the signed-in Linear user once
    /// the account loads.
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
        }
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
    }

    private func follow(_ state: AuthSession.State) {
        guard state != followedState else {
            return
        }
        followedState = state
        if state == .signedOut {
            // Sign-out deleted the saved rules and agent settings with the account data.
            rules.reset()
            agent.reset()
        }
        generation += 1
        sync?.stop()
        sync = nil
        controller = nil
        snapshot = nil
        switch state {
        case .signedIn:
            restoreThenPoll(generation: generation)
        case .sampleWorkspace:
            install(.sample())
        case .restoring, .signedOut:
            break
        }
    }

    /// Reading the cache is local and quick; the first poll then reconciles it.
    private func restoreThenPoll(generation: Int) {
        let session = session
        Task {
            let restored = await session.cache?.restore()
            guard generation == self.generation else {
                return
            }
            snapshot = restored
            install(.linear(
                tokenStore: session.tokenStore,
                initialItems: restored?.items ?? [],
                cache: session.cache
            ))
        }
    }

    private func install(_ sync: InboxSync) {
        let controller = InboxController(
            items: sync.items,
            actions: sync.actions,
            rules: rules.rules,
            exceptions: rules.exceptions,
            onConfirmed: { [weak sync] in sync?.refreshNow() }
        )
        let notifier = notifier
        sync.onSynced = { [weak controller] items, diff in
            guard let controller else {
                return
            }
            controller.applyPoll(items)
            let hidden = InboxRuleEngine.evaluate(
                items,
                rules: controller.rules,
                exceptions: controller.exceptions
            ).hiddenIDs
            notifier?.didPoll(items: items, diff: diff, hiddenIDs: hidden)
        }
        notifier?.connect(controller: controller, actions: sync.actions)
        self.sync = sync
        self.controller = controller
        sync.start(configuration: configuration, activity: activity)
    }

    private func applySettings() {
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
