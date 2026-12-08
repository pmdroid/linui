import Foundation
import LinearAPI
import LinUIAgent
import LinUICore
import Observation

/// The Agent sessions panel's tabs. One panel serves both: Linear agents
/// (sessions of agents delegated in Linear, such as Paws) and Local agent
/// (Codex runs LinUI starts for review suggestions).
public enum AgentSessionsTab: String, CaseIterable, Identifiable, Sendable {
    case linear
    case local

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .linear: "Linear agents"
        case .local: "Local agent"
        }
    }
}

/// Shows and hides the floating panel. The app target supplies it, because
/// the panel is an AppKit `NSPanel`.
@MainActor
public protocol AgentSessionsPanelPresenting: AnyObject {
    var isPanelShown: Bool { get }
    func showPanel()
    func hidePanel()
    func setKeepsPanelOnTop(_ onTop: Bool)
}

/// State the Agent sessions panel, the toolbar indicator, the menu bar entry
/// and the issue chip share, for the whole app.
///
/// It follows `AuthSession.inboxScope` like `AppInbox`: signed in, it reads
/// the selected workspace's agent sessions with that workspace's token; in
/// the sample workspace it shows sample sessions; signed out, none.
@MainActor
@Observable
public final class AgentSessionsCenter {
    public static let keepOnTopKey = "agentSessions.keepOnTop"

    /// The selected workspace's sessions. Nil when signed out.
    public private(set) var linear: LinearAgentSessionsStore?
    public var tab: AgentSessionsTab = .linear
    public var filter = LinearAgentSessionFilter()
    /// The issue open in the main window, for the This issue filter.
    public var focusedIssueID: String?
    /// The panel floats above other windows. On by default.
    public var keepsPanelOnTop: Bool {
        didSet {
            defaults.set(keepsPanelOnTop, forKey: Self.keepOnTopKey)
            presenter?.setKeepsPanelOnTop(keepsPanelOnTop)
        }
    }

    public private(set) var isPanelVisible = false

    @ObservationIgnored public weak var presenter: (any AgentSessionsPanelPresenting)?
    @ObservationIgnored private let loadsOverview: Bool
    @ObservationIgnored private let localRuns: AgentRunLog?
    @ObservationIgnored private let session: AuthSession
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var followedScope: AuthSession.InboxScope?
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isAppActive = false

    public init(
        session: AuthSession,
        defaults: UserDefaults = .standard,
        localRuns: AgentRunLog? = nil,
        loadsOverview: Bool = false
    ) {
        self.session = session
        self.localRuns = localRuns
        self.loadsOverview = loadsOverview
        self.defaults = defaults
        keepsPanelOnTop = defaults.object(forKey: Self.keepOnTopKey) as? Bool ?? true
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

    public var runningCount: Int {
        linearRunningCount + localRunningCount
    }

    public func setAppActive(_ active: Bool) {
        isAppActive = active
        linear?.setAppActive(active)
    }

    var linearRunningCount: Int {
        linear?.runningCount ?? 0
    }

    var localRunningCount: Int {
        localRuns?.runningCount ?? 0
    }

    /// The agent working on `issueID`, for the issue's chip.
    public func runningSession(forIssueID issueID: String?) -> LinearAgentSession? {
        LinearAgentSessionList.runningSession(forIssueID: issueID, in: linear?.sessions ?? [])
    }

    /// ⌥⌘A, the toolbar button and the menu bar entry.
    public func togglePanel() {
        if presenter?.isPanelShown == true {
            presenter?.hidePanel()
        } else {
            showPanel()
        }
    }

    /// Opens the panel on the Linear agents tab, selecting `sessionID` if given.
    public func showPanel(selecting sessionID: String? = nil) {
        if let sessionID {
            tab = .linear
            linear?.select(sessionID)
        }
        presenter?.showPanel()
    }

    /// The presenter reports when the panel appears and closes; the panel
    /// polls fast only while it is on screen.
    public func panelVisibilityChanged(_ visible: Bool) {
        isPanelVisible = visible
        linear?.setPanelVisible(visible && tab == .linear)
    }

    public func tabChanged() {
        linear?.setPanelVisible(isPanelVisible && tab == .linear)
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
        linear?.setPanelVisible(isPanelVisible && tab == .linear)
        linear?.start()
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
