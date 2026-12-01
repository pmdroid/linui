import Foundation
import LinearAPI
import LinUICore
import Observation

/// Which screen the app shows, driven by the `TokenStore`, plus the
/// signed-in account for the Settings window.
@MainActor
@Observable
public final class AuthSession {
    public enum State: Equatable, Sendable {
        /// Reading the Keychain at launch.
        case restoring
        /// Welcome screen.
        case signedOut
        case signedIn
        /// Browsing the bundled sample workspace without an account.
        case sampleWorkspace
    }

    public private(set) var state: State = .restoring
    /// One line for the welcome screen, such as why the user was signed out.
    public private(set) var notice: String?
    /// The signed-in user and workspace, or the sample account. Nil while
    /// loading, after a failed load, and when signed out.
    public private(set) var account: LinearAccount?
    /// Why the account couldn't be loaded, for the Settings window.
    public private(set) var accountError: String?
    /// Set while refreshed Linear tokens are only in memory because the
    /// Keychain write failed: the session works until LinUI quits.
    public private(set) var saveWarning: String?
    public private(set) var isLoadingAccount = false
    public private(set) var isSigningOut = false
    /// True while the Linear sign-in window is open or the code is being
    /// exchanged.
    public private(set) var isSigningIn = false

    public let tokenStore: TokenStore
    /// The signed-in user's offline cache. It lives exactly as long as the
    /// sign-in: every way of signing out wipes it.
    public let cache: WorkspaceCacheSync?
    private let accountFetcher: any AccountFetching
    private let signInFlow: LinearSignInFlow?
    private let localData: LocalAccountData
    private let defaults: UserDefaults

    /// - Parameters:
    ///   - accountFetcher: loads the viewer. Nil asks Linear with the
    ///     store's token.
    ///   - localData: what sign-out deletes besides the Keychain item.
    ///   - cache: the offline workspace cache. Nil keeps nothing on disk.
    ///   - signIn: the Linear OAuth sign-in. Nil hides "Sign in with Linear".
    public init(
        tokenStore: TokenStore,
        cache: WorkspaceCacheSync? = nil,
        signIn: LinearSignIn? = nil,
        accountFetcher: (any AccountFetching)? = nil,
        localData: LocalAccountData = .standard(),
        defaults: UserDefaults = .standard
    ) {
        self.tokenStore = tokenStore
        self.cache = cache
        self.accountFetcher = accountFetcher ?? LinearViewerClient(
            transport: AuthorizedTransport(tokenStore: tokenStore, base: URLSessionTransport())
        )
        self.localData = localData
        self.defaults = defaults
        signInFlow = signIn.map { LinearSignInFlow(signIn: $0) }
    }

    /// Restores the saved sign-in, then follows sign-outs and Keychain save
    /// failures until cancelled. Run it from the root view's `.task`.
    public func run() async {
        do {
            let restored = try await tokenStore.restore()
            if !restored {
                // Left over from a sign-out that didn't finish, or from an
                // account whose Keychain item was removed.
                await cache?.wipe()
            }
            if state == .restoring || state == .signedIn {
                state = restored ? .signedIn : .signedOut
            }
        } catch {
            await cache?.wipe()
            state = .signedOut
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            notice = "LinUI couldn't read the saved sign-in from the Keychain. \(reason)"
        }
        if state == .signedIn {
            Task { await loadAccount() }
        }
        await withDiscardingTaskGroup { group in
            group.addTask { await self.followSignOuts() }
            group.addTask { await self.followSaveStatus() }
        }
    }

    /// Writes in-memory tokens to the Keychain again, for the Try Again
    /// button next to `saveWarning`.
    public func retrySave() async {
        await apply(tokenStore.retrySave())
    }

    private func followSignOuts() async {
        for await reason in tokenStore.signOuts where reason == .refreshRejected {
            await cache?.wipe()
            purgeLocalData()
            state = .signedOut
            notice = "Your Linear session ended. Sign in again."
        }
    }

    private func followSaveStatus() async {
        for await status in tokenStore.saveStatuses {
            apply(status)
        }
    }

    private func apply(_ status: TokenSaveStatus) {
        switch status {
        case .saved:
            saveWarning = nil
        case let .unsaved(reason):
            saveWarning = "LinUI couldn't save the refreshed Linear sign-in to the Keychain, so you'd have to "
                + "sign in again after quitting. LinUI keeps trying. \(reason)"
        }
    }

    /// Whether the welcome screen can start a Linear sign-in.
    public var canSignIn: Bool {
        signInFlow != nil && state == .signedOut && !isSigningIn
    }

    /// Signs in with Linear: `authenticate` opens the authorize URL in the
    /// web authentication session and returns the URL that ended it. On
    /// success the app switches to the inbox and loads the `viewer`. A
    /// failure, including a cancelled window or a reply with the wrong
    /// `state`, stays on the welcome screen with its message in `notice`.
    public func signIn(authenticate: @escaping LinearSignInFlow.Authenticate) async {
        guard let signInFlow, canSignIn else {
            return
        }
        isSigningIn = true
        notice = nil
        defer { isSigningIn = false }
        do {
            try await signInFlow.run(authenticate: authenticate)
        } catch {
            notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return
        }
        state = .signedIn
        await loadAccount()
    }

    /// A sign-in reply the callback page forwarded to the app scheme while
    /// the sign-in window was open. Returns whether a sign-in took it.
    @discardableResult
    public func receiveSignInCallback(_ url: URL) -> Bool {
        signInFlow?.receive(url) ?? false
    }

    /// What the sidebar names: Northwind in the sample workspace, otherwise
    /// the loaded account (the one Settings › Accounts shows) or a
    /// placeholder until it loads.
    public var sidebarIdentity: SidebarIdentity {
        SidebarIdentity(isSampleWorkspace: state == .sampleWorkspace, account: account)
    }

    /// Sign Out also leaves the sample workspace.
    public var canSignOut: Bool {
        (state == .signedIn || state == .sampleWorkspace) && !isSigningOut
    }

    /// Asks Linear for the signed-in user and workspace. Settings calls it
    /// again to retry after a failure.
    public func loadAccount() async {
        guard state == .signedIn, !isLoadingAccount else {
            return
        }
        isLoadingAccount = true
        accountError = nil
        defer { isLoadingAccount = false }
        do {
            let loaded = try await accountFetcher.fetchAccount()
            guard state == .signedIn else {
                return
            }
            account = loaded
            // Ties the offline cache to this user; another user's cache is
            // reset. Skipped mid sign-out, which has already wiped the cache.
            if !isSigningOut {
                await cache?.setViewer(loaded.userID)
            }
        } catch {
            guard state == .signedIn else {
                return
            }
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            accountError = "Couldn't load your Linear account. \(reason)"
        }
    }

    /// Revokes the grant at Linear, clears the Keychain item, deletes cached
    /// account data and returns to the welcome screen. With no account signed
    /// in, it skips the revoke.
    public func signOut() async {
        guard !isSigningOut else {
            return
        }
        isSigningOut = true
        defer { isSigningOut = false }
        // First, so a poll that lands while Linear is revoking writes nothing.
        await cache?.wipe()
        let revoked = await tokenStore.signOut()
        let leftovers = purgeLocalData()
        state = .signedOut
        if !revoked {
            notice = "Signed out on \(LinUIPlatform.deviceName). Linear couldn't be reached to revoke the session."
        } else if !leftovers.isEmpty {
            notice = "Signed out, but some cached files couldn't be deleted."
        } else {
            notice = nil
        }
    }

    public func browseSampleWorkspace() {
        notice = nil
        accountError = nil
        account = .sample
        state = .sampleWorkspace
    }

    /// Drops the in-memory account and everything `localData` lists.
    @discardableResult
    private func purgeLocalData() -> [URL] {
        account = nil
        accountError = nil
        saveWarning = nil
        URLCache.shared.removeAllCachedResponses()
        return localData.purge(defaults: defaults)
    }
}
