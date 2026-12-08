import Foundation
import LinearAPI
import LinUICore
import Observation

/// Which screen the app shows and which workspace it shows, driven by the
/// signed-in Linear workspaces (`LinearWorkspaces`).
///
/// Every signed-in workspace has its own token store and offline cache.
/// `tokenStore`, `cache` and `account` are the selected workspace's, and
/// the inbox, issue detail and poller use only those, so switching never
/// mixes rows of two workspaces. The sample workspace is a separate mode
/// without tokens: browsing it leaves the real workspaces signed in.
@MainActor
@Observable
public final class AuthSession {
    public enum State: Equatable, Sendable {
        /// Reading the Keychain at launch.
        case restoring
        /// Welcome screen.
        case signedOut
        /// Showing the selected Linear workspace.
        case signedIn
        /// Browsing the bundled sample workspace without an account.
        case sampleWorkspace
    }

    /// What the inbox polls: nothing, the sample inbox, or one workspace.
    public enum InboxScope: Equatable, Sendable {
        case none
        case sample
        case workspace(String)
    }

    public private(set) var state: State = .restoring
    /// One line for the welcome screen, such as why the user was signed out.
    public private(set) var notice: String?
    /// One line for Settings › Accounts, such as a workspace whose session
    /// ended while others stay signed in.
    public private(set) var accountsNotice: String?
    public private(set) var isSigningOut = false
    /// True while the Linear sign-in window is open or the code is being
    /// exchanged.
    public private(set) var isSigningIn = false

    /// Every signed-in Linear workspace and the selected one.
    public let workspaces: LinearWorkspaces
    @ObservationIgnored private let signInFlow: LinearSignInFlow?
    @ObservationIgnored private let localData: LocalAccountData
    @ObservationIgnored private let defaults: UserDefaults
    private var isReloadingWorkspaces = false

    /// - Parameters:
    ///   - workspaces: the signed-in workspaces, their tokens and caches.
    ///   - signIn: the Linear OAuth sign-in, saving into
    ///     `workspaces.grants`. Nil hides "Sign in with Linear".
    ///   - localData: what signing out of every workspace deletes besides
    ///     the Keychain items.
    public init(
        workspaces: LinearWorkspaces,
        signIn: LinearSignIn? = nil,
        localData: LocalAccountData = .standard(),
        defaults: UserDefaults = .standard
    ) {
        self.workspaces = workspaces
        self.localData = localData
        self.defaults = defaults
        signInFlow = signIn.map { LinearSignInFlow(signIn: $0) }
    }

    public convenience init(
        config: OAuthClientConfig,
        caches: (any WorkspaceCacheProviding)? = nil,
        appCallback: URL = LinearRedirect.appFallback
    ) {
        let client = OAuthTokenClient(clientID: config.linearClientID, transport: URLSessionTransport())
        let grants = LinearWorkspaceGrants(vault: KeychainTokenVault(), client: client)
        let workspaces = LinearWorkspaces(grants: grants, caches: caches)
        let signIn = LinearSignIn(
            config: config,
            tokenClient: client,
            grants: grants,
            appCallback: appCallback
        )
        self.init(workspaces: workspaces, signIn: signIn)
    }

    // MARK: - The selected workspace

    /// The selected workspace's tokens. Nil when signed out and in the
    /// sample workspace.
    public var tokenStore: TokenStore? {
        state == .signedIn ? workspaces.selected?.tokenStore : nil
    }

    /// The selected workspace's offline cache.
    public var cache: WorkspaceCacheSync? {
        state == .signedIn ? workspaces.selected?.cache : nil
    }

    /// The selected workspace's user and workspace, or the sample account.
    /// Nil while loading, after a failed load, and when signed out.
    public var account: LinearAccount? {
        switch state {
        case .sampleWorkspace:
            .sample
        case .signedIn:
            workspaces.selected?.account
        case .restoring, .signedOut:
            nil
        }
    }

    /// Why the selected workspace's account couldn't be loaded.
    public var accountError: String? {
        state == .signedIn ? workspaces.selected?.accountError : nil
    }

    public var isLoadingAccount: Bool {
        workspaces.selected?.isLoadingAccount ?? false
    }

    /// Set while refreshed tokens of any workspace are only in memory
    /// because the Keychain write failed: the session works until LinUI quits.
    public var saveWarning: String? {
        workspaces.workspaces.lazy.compactMap(\.saveWarning).first
    }

    /// What `AppInbox` polls.
    public var inboxScope: InboxScope {
        switch state {
        case .sampleWorkspace:
            .sample
        case .signedIn:
            workspaces.selectedID.map(InboxScope.workspace) ?? .none
        case .restoring, .signedOut:
            .none
        }
    }

    /// What the sidebar names: Northwind in the sample workspace, otherwise
    /// the selected workspace's account or a placeholder until it loads.
    public var sidebarIdentity: SidebarIdentity {
        SidebarIdentity(isSampleWorkspace: state == .sampleWorkspace, account: account)
    }

    /// The header's workspace menu.
    public var switcher: WorkspaceSwitcherState {
        WorkspaceSwitcherState(
            workspaces: workspaces.workspaces.map { LinearWorkspaceDirectory.Entry(
                id: $0.id,
                account: $0.account
            ) },
            selectedID: state == .signedIn ? workspaces.selectedID : nil,
            isSampleSelected: state == .sampleWorkspace
        )
    }

    // MARK: - Launch

    /// Restores every saved sign-in, then follows ended sessions until
    /// cancelled. Run it once at launch.
    public func run() async {
        do {
            let restored = try await workspaces.restore()
            if state == .restoring || state == .signedIn {
                state = restored ? .signedIn : .signedOut
            }
        } catch {
            state = .signedOut
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            notice = "LinUI couldn't read the saved sign-in from the Keychain. \(reason)"
        }
        if !workspaces.isEmpty {
            Task { await workspaces.loadAccounts() }
        }
        await workspaces.follow { [weak self] ended in
            await self?.sessionEnded(ended)
        }
    }

    #if os(macOS)
        /// Refreshes the list on activation in case the other app changed it.
        public func reloadWorkspaces() async {
            guard state != .restoring, !isReloadingWorkspaces, !isSigningIn, !isSigningOut else {
                return
            }
            isReloadingWorkspaces = true
            defer { isReloadingWorkspaces = false }
            guard let restored = try? await workspaces.restore() else {
                return
            }
            if state != .sampleWorkspace {
                state = restored ? .signedIn : .signedOut
            }
            if restored {
                await workspaces.loadAccounts(onlyMissing: true)
            }
        }
    #endif

    /// Linear refused one workspace's refresh token. The other workspaces
    /// stay signed in; without any, the app returns to the welcome screen.
    private func sessionEnded(_ ended: LinearWorkspaces.Workspace) async {
        let name = ended.account?.workspaceName ?? "Linear"
        if workspaces.isEmpty {
            purgeLocalData()
            if state == .signedIn {
                state = .signedOut
            }
            notice = "Your Linear session ended. Sign in again."
        } else {
            accountsNotice = "Your session for \(name) ended. Add the workspace again to keep using it."
        }
    }

    /// Writes in-memory tokens to the Keychain again, for the Try Again
    /// button next to `saveWarning`.
    public func retrySave() async {
        await workspaces.retrySave()
    }

    /// Loads the selected workspace's account. Settings calls it again to
    /// retry after a failure.
    public func loadAccount() async {
        guard state == .signedIn, let id = workspaces.selectedID else {
            return
        }
        await workspaces.loadAccount(id)
    }

    // MARK: - Signing in and switching

    /// Whether a Linear sign-in can start: from the welcome screen, or to
    /// add another workspace.
    public var canSignIn: Bool {
        signInFlow != nil && state != .restoring && !isSigningIn && !isSigningOut && !isReloadingWorkspaces
    }

    /// Signs in with Linear: `authenticate` opens the authorize URL in the
    /// web authentication session and returns the URL that ended it.
    /// Linear's authorize page chooses the workspace. A new workspace is
    /// added next to the signed-in ones; signing in to one that is already
    /// there replaces only its tokens. Either way it becomes the selected
    /// workspace. A failure, including a cancelled window or a reply with
    /// the wrong `state`, leaves everything as it was with its message in
    /// `notice` (welcome screen) or `accountsNotice` (Settings).
    public func signIn(authenticate: @escaping LinearSignInFlow.Authenticate) async {
        guard let signInFlow, canSignIn else {
            return
        }
        isSigningIn = true
        notice = nil
        accountsNotice = nil
        defer { isSigningIn = false }
        do {
            try await signInFlow.run(authenticate: authenticate)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if workspaces.isEmpty {
                notice = message
            } else {
                accountsNotice = message
            }
            return
        }
        await workspaces.didSignIn()
        state = .signedIn
    }

    /// A sign-in reply the callback page forwarded to the app scheme while
    /// the sign-in window was open. Returns whether a sign-in took it.
    @discardableResult
    public func receiveSignInCallback(_ url: URL) -> Bool {
        signInFlow?.receive(url) ?? false
    }

    /// Shows another signed-in workspace, also from the sample workspace.
    public func select(workspaceID: String) {
        guard workspaces.workspace(workspaceID) != nil else {
            return
        }
        workspaces.select(workspaceID)
        state = .signedIn
    }

    /// Browses the sample workspace. Signed-in workspaces stay signed in and
    /// nothing is written to the Keychain.
    public func browseSampleWorkspace() {
        notice = nil
        state = .sampleWorkspace
    }

    /// Back from the sample workspace to the selected Linear workspace.
    /// Without one it is a full sign-out back to the welcome screen, which
    /// also deletes what was saved while browsing.
    public func leaveSampleWorkspace() async {
        guard state == .sampleWorkspace else {
            return
        }
        if workspaces.isEmpty {
            await signOut()
        } else {
            state = .signedIn
        }
    }

    /// The app menu's sign-out item: leaves the sample workspace, or signs
    /// out of every workspace.
    public var signOutCommandTitle: String {
        if state == .sampleWorkspace {
            return "Leave Sample Workspace"
        }
        return workspaces.workspaces.count > 1 ? "Sign Out of All Workspaces" : "Sign Out"
    }

    public func performSignOutCommand() async {
        if state == .sampleWorkspace {
            await leaveSampleWorkspace()
        } else {
            await signOut()
        }
    }

    // MARK: - Signing out

    /// Sign Out also leaves the sample workspace.
    public var canSignOut: Bool {
        (state == .signedIn || state == .sampleWorkspace) && !isSigningOut
    }

    /// Signs out of one workspace: revokes its grant at Linear and deletes
    /// its Keychain item and cached inbox. The others stay signed in.
    /// Signing out of the last one is `signOut()`.
    public func signOut(workspaceID: String) async {
        guard !isSigningOut, let workspace = workspaces.workspace(workspaceID) else {
            return
        }
        guard workspaces.workspaces.count > 1 else {
            await signOut()
            return
        }
        isSigningOut = true
        defer { isSigningOut = false }
        let revoked = await workspaces.remove(workspaceID)
        let name = workspace.account?.workspaceName ?? "the workspace"
        accountsNotice = revoked
            ? nil
            : "Signed out of \(name) on \(LinUIPlatform.deviceName). Linear couldn't be reached to revoke the session."
    }

    /// Signs out of every workspace: revokes each grant at Linear, clears
    /// the Keychain items, deletes cached account data and returns to the
    /// welcome screen. Also leaves the sample workspace.
    public func signOut() async {
        guard !isSigningOut else {
            return
        }
        isSigningOut = true
        defer { isSigningOut = false }
        let revoked = await workspaces.removeAll()
        let leftovers = purgeLocalData()
        state = .signedOut
        accountsNotice = nil
        if !revoked {
            notice = "Signed out on \(LinUIPlatform.deviceName). Linear couldn't be reached to revoke the session."
        } else if !leftovers.isEmpty {
            notice = "Signed out, but some cached files couldn't be deleted."
        } else {
            notice = nil
        }
    }

    /// Deletes everything `localData` lists.
    @discardableResult
    private func purgeLocalData() -> [URL] {
        URLCache.shared.removeAllCachedResponses()
        return localData.purge(defaults: defaults)
    }
}
