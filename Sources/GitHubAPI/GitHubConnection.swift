import Foundation
import LinearAPI
import Observation

/// GitHub connection state for the review pane and Settings.
///
/// GitHub is optional: the inbox works without it, and the review pane shows
/// a connect prompt until `state` is `.connected`. This model has no SwiftUI
/// dependency so its transitions are tested on any host.
@MainActor
@Observable
public final class GitHubConnection {
    public enum State: Equatable, Sendable {
        /// Reading the Keychain at launch.
        case restoring
        case disconnected
        /// Asking GitHub for a device code.
        case requestingCode
        /// Waiting for the user to enter the code on github.com.
        case awaitingUser(GitHubDeviceAuthorization)
        /// Code accepted; loading the account.
        case finishing
        case connected(GitHubAccount)
    }

    public private(set) var state: State = .restoring
    /// One line for the connect prompt, such as why the last attempt failed.
    public private(set) var notice: String?
    /// Set while a refreshed GitHub token is only in memory because the
    /// Keychain write failed: the connection works until LinUI quits.
    public private(set) var saveWarning: String?

    public let tokenStore: GitHubTokenStore
    /// False while the checked-in placeholder client ID is in use. Connect is
    /// then disabled with an explanation.
    public let isConfigured: Bool

    private let client: GitHubAuthClient
    private var signInTask: Task<Void, Never>?
    /// Bumped per connect attempt so a cancelled attempt can't overwrite the
    /// state of a newer one.
    private var attempt = 0
    private var isRunning = false

    public init(client: GitHubAuthClient, tokenStore: GitHubTokenStore) {
        self.client = client
        self.tokenStore = tokenStore
        isConfigured = !client.clientID.isEmpty && !client.clientID.hasPrefix("YOUR_")
    }

    public var account: GitHubAccount? {
        if case let .connected(account) = state {
            return account
        }
        return nil
    }

    public var isConnecting: Bool {
        switch state {
        case .requestingCode, .awaitingUser, .finishing:
            true
        case .restoring, .disconnected, .connected:
            false
        }
    }

    /// Restores the saved credential, then follows sign-outs and Keychain
    /// save failures until cancelled. Run it from a view's `.task`; a second
    /// concurrent call returns at once.
    public func run() async {
        guard !isRunning else {
            return
        }
        isRunning = true
        defer { isRunning = false }
        do {
            let account = try await tokenStore.restore()
            if state == .restoring {
                state = account.map(State.connected) ?? .disconnected
            }
        } catch {
            if state == .restoring {
                state = .disconnected
            }
            notice = "LinUI couldn't read the saved GitHub sign-in from the Keychain. \(Self.reason(error))"
        }
        await withDiscardingTaskGroup { group in
            group.addTask { await self.followSignOuts() }
            group.addTask { await self.followSaveStatus() }
        }
    }

    /// Writes an in-memory credential to the Keychain again, for the Try
    /// Again button next to `saveWarning`.
    public func retrySave() async {
        await apply(tokenStore.retrySave())
    }

    private func followSignOuts() async {
        for await reason in tokenStore.signOuts where reason == .sessionEnded {
            if case .connected = state {
                state = .disconnected
                notice = "Your GitHub session ended. Connect again to load pull requests."
            }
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
            saveWarning = Self.saveWarning(reason: reason)
        }
    }

    static func saveWarning(reason: String) -> String {
        "LinUI couldn't save the refreshed GitHub token to the Keychain, so you'd have to connect again "
            + "after quitting. LinUI keeps trying. \(reason)"
    }

    /// Starts a device-flow sign-in. The view shows the code from
    /// `.awaitingUser` and opens the verification page.
    public func connect() {
        guard isConfigured else {
            notice = Self.notConfiguredNotice
            return
        }
        guard !isConnecting else {
            return
        }
        signInTask?.cancel()
        attempt += 1
        let current = attempt
        notice = nil
        state = .requestingCode
        signInTask = Task { await self.signIn(attempt: current) }
    }

    /// Stops polling and returns to the connect prompt.
    public func cancelConnect() {
        guard isConnecting else {
            return
        }
        attempt += 1
        signInTask?.cancel()
        signInTask = nil
        notice = nil
        state = .disconnected
    }

    /// Forgets the GitHub credential on this Mac. The Linear sign-in is not
    /// affected.
    public func signOut() async {
        cancelConnect()
        await tokenStore.signOut()
        state = .disconnected
        notice = nil
        saveWarning = nil
    }

    public static let notConfiguredNotice =
        "This build has no GitHub App client ID. Add it to Config/oauth.json and rebuild; see docs/github-auth.md."

    private func signIn(attempt current: Int) async {
        do {
            let authorization = try await client.requestDeviceCode()
            guard current == attempt else {
                return
            }
            state = .awaitingUser(authorization)
            let tokens = try await client.pollForTokens(authorization)
            guard current == attempt else {
                return
            }
            state = .finishing
            let account = try await client.fetchAccount(accessToken: tokens.accessToken)
            guard current == attempt else {
                return
            }
            do {
                try await tokenStore.signIn(with: GitHubCredential(tokens: tokens, account: account))
            } catch {
                throw CredentialSaveFailed(reason: Self.reason(error))
            }
            state = .connected(account)
        } catch {
            guard current == attempt else {
                return
            }
            state = .disconnected
            notice = error is CancellationError ? nil : Self.message(for: error)
        }
        signInTask = nil
    }

    static func message(for error: any Error) -> String {
        switch error {
        case GitHubAuthError.accessDenied:
            "GitHub sign-in was cancelled."
        case GitHubAuthError.codeExpired:
            "The code expired before it was entered. Try again."
        case GitHubAuthError.deviceFlowDisabled:
            "Device flow is turned off for this GitHub App. Enable it in the app's settings on GitHub."
        case GitHubAuthError.incorrectClientCredentials:
            "GitHub doesn't recognise this build's client ID. Check Config/oauth.json."
        case let error as CredentialSaveFailed:
            "Signed in, but LinUI couldn't save the token to the Keychain. \(error.reason)"
        default:
            "GitHub couldn't be reached. Check your connection and try again."
        }
    }

    private static func reason(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}

/// The Keychain write after a successful sign-in failed.
private struct CredentialSaveFailed: Error {
    /// The Keychain error, such as the `OSStatus` text.
    var reason: String
}
