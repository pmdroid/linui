import LinearAPI
import LinUICore
import Observation

/// Follows `AuthSession.inboxScope` like `AppInbox`: signed in, it reads
/// the selected workspace's agent sessions with that workspace's token; in
/// the sample workspace it shows sample sessions; signed out, none.
@MainActor
@Observable
public final class AgentSessionsCenter {
    /// The selected workspace's sessions. Nil when signed out.
    public private(set) var linear: LinearAgentSessionsStore?
    private var isOverviewVisible = false

    var workspaceID: String? {
        switch followedScope {
        case .sample: LinearAccount.sample.workspaceID
        case let .workspace(id): id
        case .some(.none), nil: nil
        }
    }

    @ObservationIgnored private let loadsOverview: Bool
    @ObservationIgnored private let session: AuthSession
    @ObservationIgnored private var followedScope: AuthSession.InboxScope?
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isAppActive = false

    public init(session: AuthSession, loadsOverview: Bool = false) {
        self.session = session
        self.loadsOverview = loadsOverview
    }

    /// Starts following the sign-in. Call once at launch.
    public func start() {
        guard !isStarted else {
            return
        }
        isStarted = true
        followScope()
        followViewer()
    }

    func overviewVisibilityChanged(_ visible: Bool) {
        isOverviewVisible = visible
        linear?.setOverviewVisible(visible)
    }

    public func setAppActive(_ active: Bool) {
        isAppActive = active
        linear?.setAppActive(active)
    }

    /// Waits for the store for this workspace before applying the link.
    func select(_ link: AgentSessionDeepLink) -> Bool {
        guard followedScope == session.inboxScope, workspaceID == link.workspaceID,
              let linear else { return false }
        linear.select(link.sessionID)
        return true
    }

    private func followScope() {
        let scope = withObservationTracking {
            session.inboxScope
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.followScope()
            }
        }
        guard scope != followedScope else {
            return
        }
        followedScope = scope
        linear?.stop()
        linear = makeStore(for: scope)
        linear?.setAppActive(isAppActive)
        if isOverviewVisible {
            linear?.setOverviewVisible(true)
        } else {
            linear?.start()
        }
    }

    private func followViewer() {
        let viewerID = withObservationTracking {
            session.account?.userID
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.followViewer()
            }
        }
        if followedScope == .sample {
            linear?.viewerID = SampleWorkspace.viewer.id
        } else {
            linear?.viewerID = viewerID
        }
    }

    var canRemoveDelegate: Bool {
        if case .workspace = session.inboxScope {
            return true
        }
        return false
    }

    func removeDelegate(issueID: String) async throws {
        guard case let .workspace(id) = session.inboxScope,
              let workspace = session.workspaces.workspace(id)
        else { return }
        let transport = AuthorizedTransport(tokenStore: workspace.tokenStore, base: URLSessionTransport())
        try await LinearAgentSessionClient(transport: transport).removeDelegate(issueID: issueID)
    }

    private func makeStore(for scope: AuthSession.InboxScope) -> LinearAgentSessionsStore? {
        switch scope {
        case .none:
            return nil
        case .sample:
            return LinearAgentSessionsStore(
                fetcher: SampleLinearAgentSessions(),
                replies: SampleCommentCreator(),
                viewerID: SampleWorkspace.viewer.id,
                loadsOverview: loadsOverview
            )
        case let .workspace(id):
            guard let workspace = session.workspaces.workspace(id) else {
                return nil
            }
            let transport = AuthorizedTransport(tokenStore: workspace.tokenStore, base: URLSessionTransport())
            let cache: any LinearAgentSessionCaching = FileLinearAgentSessionCache.standard(workspaceID: id)
                ?? InMemoryLinearAgentSessionCache()
            return LinearAgentSessionsStore(
                fetcher: LinearAgentSessionClient(transport: transport),
                replies: LinearCommentClient(transport: transport),
                cache: cache,
                viewerID: session.account?.userID,
                loadsOverview: loadsOverview
            )
        }
    }
}
